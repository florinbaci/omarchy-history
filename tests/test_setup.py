"""install.sh and uninstall.sh, run for real in a throwaway home folder against
a temporary Postgres. sudo, pacman, systemctl, Hyprland and Omarchy are stubs.
Run: python3 -m unittest discover -s tests"""
import getpass, os, shutil, subprocess, tempfile, unittest

REPO = os.path.realpath(os.path.join(os.path.dirname(__file__), ".."))
ME = getpass.getuser()
STUBS = {
    # `sudo -u postgres cmd` runs cmd as the test cluster's superuser.
    "sudo": 'if [ "$1" = -u ]; then shift 2; PGUSER=postgres exec "$@"; fi\n[ "$1" = test ] && exit 0\nexec "$@"',
    "pacman": 'echo "pacman $*" >> "$LOG"',
    "systemctl": 'echo "systemctl $*" >> "$LOG"; case "$*" in *is-enabled*) [ -f "$HOME/enabled" ];; *enable*timer) touch "$HOME/enabled";; esac',
    "hyprctl": "echo '[]'", "omarchy": "echo io.github.florinbaci.history",
    "pgrep": "exit 1", "pkill": "exit 1",
}


@unittest.skipUnless(shutil.which("initdb") and shutil.which("pg_ctl"), "needs PostgreSQL installed")
class Setup(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.pg = tempfile.mkdtemp(prefix="hist-pg-")
        subprocess.run(["initdb", "-U", "postgres", "-A", "trust", "-N", "--locale=C.UTF-8", "-E", "UTF8", "-D", cls.pg + "/d"],
                       check=True, capture_output=True)
        subprocess.run(["pg_ctl", "-w", "-D", cls.pg + "/d", "-l", cls.pg + "/log", "-o",
                        f"-k {cls.pg} -c listen_addresses='' -c fsync=off", "start"], check=True, stdout=subprocess.DEVNULL)

    @classmethod
    def tearDownClass(cls):
        subprocess.run(["pg_ctl", "-m", "immediate", "-D", cls.pg + "/d", "stop"], stdout=subprocess.DEVNULL)
        shutil.rmtree(cls.pg)

    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="hist-home-")
        self.addCleanup(shutil.rmtree, self.home)
        os.mkdir(self.home + "/stubs")
        for name, body in STUBS.items():
            with open(f"{self.home}/stubs/{name}", "w") as f:
                f.write("#!/bin/bash\n" + body + "\n")
            os.chmod(f.name, 0o755)
        self.cfg = self.home + "/.config/history/config"
        self.units = self.home + "/.config/systemd/user"
        self.addCleanup(self.drop_all)

    def drop_all(self):
        for db in self.dbs():
            self.sql(f'drop database "{db}"')

    def run_sh(self, script, *args, typed=""):
        env = dict(os.environ, HOME=self.home, LOG=self.home + "/log", HISTORY_PGSOCKET=self.pg,
                   PATH=self.home + "/stubs:" + os.environ["PATH"], PYTHONDONTWRITEBYTECODE="1")
        r = subprocess.run(["bash", f"{REPO}/{script}", *args], input=typed, env=env, text=True,
                           capture_output=True, timeout=60)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        return r.stdout

    def sql(self, q, db="postgres"):
        return subprocess.run(["psql", "-XAtq", "-h", self.pg, "-U", "postgres", "-d", db, "-c", q],
                              check=True, capture_output=True, text=True).stdout.split()

    def dbs(self):
        return self.sql("select datname from pg_database where datname not in ('postgres','template0','template1')")

    def read(self, path):
        with open(path) as f:
            return f.read()

    def write(self, path, text):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w") as f:
            f.write(text)

    def log(self):
        return self.read(self.home + "/log")

    def test_enter_everywhere_turns_no_collection_on(self):
        self.run_sh("install.sh", typed="\n" * 10)
        self.assertIn("HISTORY_ENRICH_PER_RUN=0\n", self.read(self.cfg))
        self.assertFalse(os.path.exists(self.units))
        self.assertNotIn("history-collect", self.log())
        self.assertNotIn("yt-dlp", self.log())
        self.assertNotIn("inotify", self.log())

    def test_yes_is_only_the_basics(self):
        self.run_sh("install.sh", "--yes")
        self.assertFalse(os.path.exists(self.units))
        self.assertIn("HISTORY_ENRICH_PER_RUN=0\n", self.read(self.cfg))
        self.assertEqual(os.stat(self.cfg).st_mode & 0o777, 0o600)

    def test_youtube_only_when_asked_for(self):
        out = self.run_sh("install.sh", "--yes", "--save")
        self.assertIn("SENDS DATA OUT", out)
        self.assertIn("enable --now history-collect.timer", self.log())
        self.assertIn("HISTORY_ENRICH_PER_RUN=0\n", self.read(self.cfg))
        self.run_sh("install.sh", "--yes", "--youtube")
        self.assertIn("HISTORY_ENRICH_PER_RUN=20\n", self.read(self.cfg))
        self.run_sh("install.sh", "--yes", "--no-youtube")
        self.assertIn("HISTORY_ENRICH_PER_RUN=0\n", self.read(self.cfg))

    def test_existing_history_database_is_not_reused_or_dropped(self):
        self.sql("create database history")
        self.run_sh("install.sh", "--yes")
        self.assertEqual(len(self.dbs()), 2)
        self.assertEqual(self.sql("select count(*) from pg_tables where schemaname='public'", "history"), ["0"])
        self.run_sh("uninstall.sh", "--purge", typed="yes\n")
        self.assertEqual(self.dbs(), ["history"])
        self.assertFalse(os.path.exists(self.cfg))

    def test_purge_needs_a_typed_yes(self):
        self.run_sh("install.sh", "--yes")
        for typed in ("", "\n", "y\n"):
            self.run_sh("uninstall.sh", "--purge", typed=typed)
            self.assertEqual(len(self.dbs()), 1)

    def test_purge_refuses_what_it_did_not_create(self):
        self.run_sh("install.sh", "--yes")
        good, (db,) = self.read(self.cfg), self.dbs()
        self.sql("create database other")
        self.sql("create database omarchy_history_0123456789ab")
        for bad in (good.replace(f"PGDATABASE={db}", "PGDATABASE=other"),
                    good.replace(db.split("_")[-1], "0123456789ab"),      # right name, no mark in it
                    good.replace(f"PGHOST={self.pg}", "PGHOST=localhost"),
                    "\n".join(l for l in good.splitlines() if "INSTALL_ID" not in l) + "\n"):
            self.write(self.cfg, bad)
            self.assertIn("NOT deleted", self.run_sh("uninstall.sh", "--purge", typed="yes\nyes\n"))
            self.assertEqual(len(self.dbs()), 3)
            self.assertTrue(os.path.exists(self.cfg))
        self.write(self.cfg, good)
        self.sql(f"alter database {db} owner to postgres")
        self.assertIn("NOT deleted", self.run_sh("uninstall.sh", "--purge", typed="yes\n"))
        self.assertEqual(len(self.dbs()), 3)

    def test_foreign_commands_and_units_stay(self):
        hist, svc = self.home + "/.local/bin/hist", self.units + "/history-collect.service"
        self.write(hist, "mine")
        self.write(svc, "[Service]\nExecStart=/bin/mine\n")
        out = self.run_sh("install.sh", "--yes", "--save")
        self.assertIn("kept your existing", out)
        self.assertNotIn("enable --now history-collect.timer", self.log())
        self.run_sh("uninstall.sh")
        self.assertEqual(self.read(hist), "mine")
        self.assertIn("/bin/mine", self.read(svc))

    def test_uninstall_removes_its_own(self):
        self.run_sh("install.sh", "--yes", "--save")
        self.assertEqual(len(os.listdir(self.units)), 2)
        self.run_sh("uninstall.sh")
        self.assertEqual(os.listdir(self.units), [])
        self.assertEqual(os.listdir(self.home + "/.local/bin"), [])
        self.assertEqual(len(self.dbs()), 1)

    def test_units_from_0_1_0_are_recognised(self):
        self.write(self.units + "/history-collect.service", f"[Service]\nExecStart=/usr/bin/python3 {REPO}/bin/history-collect\n")
        self.write(self.units + "/history-collect.timer", "[Unit]\nDescription=History: save browser history every 15 min\n")
        self.run_sh("uninstall.sh")
        self.assertEqual(os.listdir(self.units), [])


if __name__ == "__main__":
    unittest.main()
