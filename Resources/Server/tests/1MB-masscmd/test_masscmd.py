"""Exercise the public MassCMD CLI in an isolated server directory."""

import json
import os
from pathlib import Path
import pty
import shutil
import signal
import sqlite3
import subprocess
import tempfile
import time
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / "1MB-masscmd.sh"
JAVA = "c5255eef-11e7-48f1-a89d-a8d2acbdd65f"
BEDROCK = "00000000-0000-0000-0009-015aa6712345"


class MassCmd(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name).resolve()
        self.server = self.root / "test server"
        self.server.mkdir()
        self.script = self.server / SCRIPT.name
        shutil.copy2(SCRIPT, self.script)
        self.env = dict(os.environ, TMUX_TMPDIR=str(self.root))
        self.env.pop("TMUX", None)
        self.env.pop("TMUX_PANE", None)
        tools = self.root / "bin"
        tools.mkdir()
        self.env["PATH"] = str(tools) + os.pathsep + self.env["PATH"]
        for name in ("tmux", "ps", "sleep"):
            shutil.copyfile(Path(__file__).with_name("fake-console.sh"), tools / name)
            (tools / name).chmod(0o700)
            self.assertEqual(shutil.which(name, path=self.env["PATH"]), str(tools / name))
        self.received = self.root / "received"

    def cmi(self, *rows):
        db = self.server / "plugins/CMI/cmi.sqlite.db"
        db.parent.mkdir(parents=True, exist_ok=True)
        con = sqlite3.connect(db)
        try:
            con.execute("CREATE TABLE users (userName TEXT, player_uuid TEXT, nickName TEXT, FakeAccount INTEGER)")
            con.executemany("INSERT INTO users VALUES (?, ?, ?, ?)", rows)
            con.commit()
        finally:
            con.close()
        return db

    def cache(self, *rows):
        (self.server / "usercache.json").write_text(json.dumps(
            [{"name": name, "uuid": uuid} for name, uuid in rows]))

    def run_cli(self, *args, status=0):
        result = subprocess.run(
            [self.script, *args], cwd=self.root, env=self.env, timeout=5,
            stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
            text=True,
        )
        self.assertEqual(result.returncode, status, result.stdout)
        return result.stdout

    def interactive(self, *args, keys, status=0):
        master, slave = pty.openpty()
        try:
            with subprocess.Popen([self.script, *args], cwd=self.root, env=self.env,
                                  stdin=slave, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True) as proc:
                os.write(master, keys)
                try:
                    output, _ = proc.communicate(timeout=5)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    output, _ = proc.communicate()
                    self.fail(f"Prompt timed out: {output}")
                self.assertEqual(proc.returncode, status, output)
                return output
        finally:
            os.close(master)
            os.close(slave)

    def test_help_explains_both_files_and_confirmation(self):
        help_text = self.run_cli("--help")
        for word in ("cmd", "commands.txt", "banlist.txt", "--dry-run", "--check", "confirm"):
            self.assertIn(word, help_text)

    def test_command_preview_preserves_order_duplicates_and_text(self):
        data = (b"\xef\xbb\xbf  # heading\r\n\r\n  list  \r\n"
                b'say  "hi" # $(touch mistake) \\\\ X;\r\nlist')
        source = self.server / "commands.txt"
        source.write_bytes(data)
        preview = self.run_cli("cmd", "--dry-run")
        self.assertIn('  3 | list\n  4 | say  "hi" # $(touch mistake) \\\\ X;\n  5 | list\n', preview)
        self.assertIn("3 commands", preview)
        self.assertIn("3s", preview)
        self.assertIn("6s", preview)
        self.assertFalse((self.root / "mistake").exists())
        self.assertEqual(source.read_bytes(), data)

    def test_ban_preview_keeps_first_spelling_and_bedrock_prefix(self):
        (self.server / "banlist.txt").write_bytes(b" Alex_1 \r\nalex_1\n.Alex_1\n.ALEX_1\nBen")
        preview = self.run_cli("ban", "--dry-run")
        reason = "Stolen accounts not welcome - buy minecraft to play"
        self.assertIn(f"  1 | cmi ban Alex_1 {reason} -s\n", preview)
        self.assertIn(f"  3 | cmi ban .Alex_1 {reason} -s\n", preview)
        self.assertIn(f"  5 | cmi ban Ben {reason} -s\n", preview)
        self.assertIn("2 duplicates skipped", preview)
        self.assertIn("3 bans, 3s apart. Total delay: 6s.", preview)

    def test_one_invalid_username_blocks_the_whole_batch(self):
        for name in ("@a", "Alice hacked", "foo;bar", "ab", ".","A"*17, ".A.b", "/say", "-s"):
            with self.subTest(name=name):
                (self.server / "banlist.txt").write_text(f"Alex\n# comment\n{name}\nBen\n")
                error = self.run_cli("ban", "--dry-run", status=1)
                self.assertIn("username on line 3", error)
                self.assertNotIn("cmi ban Alex", error)

    def test_custom_path_delay_and_reason(self):
        (self.root / "bot list.txt").write_text("Alpha\nBeta\n")
        preview = self.run_cli("ban", "bot list.txt", "--delay", "1",
                               "--reason", "Unwanted bots", "--dry-run")
        self.assertIn("1 | cmi ban Alpha Unwanted bots -s", preview)
        self.assertIn("2 bans, 1s apart", preview)
        commands = self.root / "staff tasks.txt"
        commands.write_text("list\ntps\n")
        self.assertIn("2 commands, 0s apart", self.run_cli("cmd", "--dry-run", commands, "--delay", "0"))

    def test_bad_arguments_are_never_silently_ignored(self):
        for file in ("commands.txt", "banlist.txt"):
            (self.server / file).write_text("Alpha\n")
        for args in (("bad",), ("cmd", "--dryrun"), ("cmd", "--delay"),
                     ("cmd", "--delay", "0.5"), ("cmd", "--delay", "-1"),
                     ("cmd", "--delay", "86401"), ("cmd", "--delay", "0", "--delay", "1"),
                     ("cmd", "--reason", "Bad"), ("ban", "--reason", "    "),
                     ("ban", "--reason", "oops\nstop"), ("ban", "--reason", "--dry-run"),
                     ("cmd", "--dry-run"), ("cmd", "a.txt", "b.txt")):
            with self.subTest(args=args):
                self.run_cli(*args, "--dry-run", status=1)

    def test_unusable_files_never_preview_a_partial_batch(self):
        path = self.server / "commands.txt"
        self.assertIn("commands.txt", self.run_cli("cmd", "--dry-run", status=1))
        for data in (b"", b"  # comment\n\n", b"list\nstop\rlist\n", b"list\n\x1b[A\n",
                     b"list\nst\x00op", b"list\nsay \xff", b"list\nsay a\tb"):
            with self.subTest(data=data):
                path.write_bytes(data)
                self.assertNotIn("1 | list", self.run_cli("cmd", "--dry-run", status=1))
                self.assertEqual(path.read_bytes(), data)

    def test_enter_selects_cmd_but_never_confirms(self):
        (self.server / "commands.txt").write_text("list\n")
        output = self.interactive(keys=b"\n\n")
        self.assertIn("cmd, ban, --help", output)
        self.assertIn("1 | list", output)
        self.assertIn("[y/N]", output)
        self.assertIn("Nothing sent", output)

    def test_only_luckperms_user_operands_are_replaced(self):
        db = self.cmi(("Alex", JAVA, "Hero", 0), (".Alex", BEDROCK, "Mini", 0))
        data = ("lp user .aLeX parent add vip\n"
                "lp user ALEX  meta set suffix .Alex\n"
                "lp group Alex permission set foo.bar true\n"
                "say lp user .Alex parent add vip\n"
                "cmi ban .Alex Reason -s\n")
        source = self.server / "commands.txt"
        source.write_text(data)
        before = db.read_bytes()
        preview = self.run_cli("cmd", "--dry-run")
        self.assertIn(f"1 | lp user {BEDROCK} parent add vip", preview)
        self.assertIn(f"2 | lp user {JAVA}  meta set suffix .Alex", preview)
        self.assertIn("3 | lp group Alex permission set foo.bar true", preview)
        self.assertIn("4 | say lp user .Alex parent add vip", preview)
        self.assertIn("5 | cmi ban .Alex Reason -s", preview)
        self.assertIn(".aLeX", preview)
        self.assertEqual(source.read_text(), data)
        self.assertEqual(db.read_bytes(), before)

    def test_lp_aliases_and_both_clone_recipients(self):
        self.cmi(("Alex", JAVA, "Hero", 0), (".Alex", BEDROCK, "Mini", 0))
        aliases = ("lp", "luckperms", "perm", "perms", "permission", "permissions",
                   "/LuckPerms:LP", "luckperms:luckperms", "luckperms:perms")
        commands = [f"{alias}  U  Alex clone .Alex" for alias in aliases]
        (self.server / "commands.txt").write_text("\n".join(commands))
        preview = self.run_cli("cmd", "--dry-run")
        for alias in aliases:
            self.assertIn(f"| {alias}  U  {JAVA} clone {BEDROCK}", preview)

    def test_explicit_uuids_work_offline_but_placeholders_need_a_name(self):
        path = self.server / "commands.txt"
        path.write_text(f"lp user {JAVA.replace('-', '').upper()} clone {BEDROCK}\n")
        self.assertIn(f"| lp user {JAVA} clone {BEDROCK}", self.run_cli("cmd", "--dry-run"))
        self.cmi(("Alex", JAVA, "Hero", 0))
        path.write_text("lp user %cmi_user_uuid_Alex% parent add vip\n")
        self.assertIn(f"lp user {JAVA} parent add vip", self.run_cli("cmd", "--dry-run"))
        for bad in ("user", "u .", "user Alex clone", "user {uuid}", "u %cmi_user_uuid%",
                    "user " + "0"*32, "user @a", "u %unknown%", "user bad-name"):
            path.write_text(f"list\nlp {bad}\n")
            self.assertIn("line 2", self.run_cli("cmd", "--dry-run", status=1))

    def test_paper_cache_can_resolve_a_missing_cmi_record(self):
        self.cache((".Alex", BEDROCK), ("Bob", JAVA))
        path = self.server / "commands.txt"
        path.write_text("permissions user .ALEX parent add vip\n")
        self.assertIn(f"user {BEDROCK} parent add vip", self.run_cli("cmd", "--dry-run"))
        self.assertFalse((self.server / "plugins/CMI/cmi.sqlite.db").exists())
        self.cmi(("Bob", JAVA, "Alex", 0))
        self.assertIn(f"user {BEDROCK} parent add vip", self.run_cli("cmd", "--dry-run"))
        path.write_text("lp user Alex parent add vip\n")
        self.assertIn("line 1", self.run_cli("cmd", "--dry-run", status=1))

    def test_conflicts_renames_and_unverified_lookups_block_every_send(self):
        self.cmi(("Alex", JAVA, "Hero", 0), (".Alex", BEDROCK, "", 0),
                 ("Bot", JAVA, "", 1), ("Mixed", "1"*32, "", 0),
                 ("MIXED", "2"*32, "", 0), ("Invalid", "broken", "", 0))
        self.cache(("OldName", JAVA), (".Alex", JAVA), ("Bot", JAVA))
        path = self.server / "commands.txt"
        for name in ("OldName", ".Alex", "Bot", "Mixed", "Invalid", "Hero", "Missing"):
            with self.subTest(name=name):
                path.write_text(f"list\nlp user {name} promote vip\n")
                error = self.run_cli("cmd", "--dry-run", status=1)
                self.assertIn("line 2", error)
                self.assertNotIn("1 | list", error)
        self.cache(("Alex", JAVA), (".Alex", BEDROCK))
        path.write_text("lp user Alex promote vip\n")
        self.assertIn(f"user {JAVA} promote vip", self.run_cli("cmd", "--dry-run"))

    def test_confirmed_commands_reach_only_the_verified_pane(self):
        self.cmi((".Alex", BEDROCK, "", 0))
        data = "list\nsay 🚀 $(touch mistake) #text;\nEnter\nlp user .Alex promote vip\nlist\n"
        (self.server / "commands.txt").write_text(data)
        output = self.interactive("cmd", keys=b"y\n")
        self.assertIn("Sent 5/5", output)
        self.assertEqual(self.received.read_bytes(),
                         f"list\rsay 🚀 $(touch mistake) #text;\rEnter\rlp user {BEDROCK} promote vip\rlist\r".encode())
        self.assertEqual((self.root / "delays").read_text(), "3\n3\n3\n3\n")
        self.assertFalse((self.root / "mistake").exists())

    def test_foreground_java_behind_a_shell_and_launcher(self):
        (self.server / "commands.txt").write_text("list\n")
        # Older 1MB-start.sh runs the Bash launcher inside the pane's login shell.
        (self.root / "processes").write_text(
            "100 23 100 200 -zsh\n"
            "150 1 150 200 -zsh\n"
            "200 100 200 200 bash\n"
            "250 200 200 200 /usr/bin/java\n")
        self.assertIn("Sent 1/1", self.interactive("cmd", keys=b"y\n"))
        self.assertEqual(self.received.read_bytes(), b"list\r")

    def test_check_accepts_java_as_pane_owner_and_reports_wrong_directory(self):
        (self.root / "processes").write_text("100 23 100 100 java\n")
        self.assertIn("Nothing sent", self.run_cli("--check"))
        (self.root / "panes").write_text(f"mcserver|23|%17|100|/dev/ttys099|0|0|0|0|6|2|{self.root}\n")
        self.assertIn("directory", self.run_cli("--check", status=1))
        self.assertFalse(self.received.exists())

    def test_java_must_be_unique_foreground_and_belong_to_the_pane(self):
        (self.server / "commands.txt").write_text("list\n")
        shell = "100 23 100 200 -zsh\n200 100 200 200 bash\n"
        java = "250 200 200 200 /usr/bin/java\n"
        for processes in (
            shell + "250 200 250 200 /usr/bin/java\n",  # background
            shell + "250 200 0 0 /usr/bin/java\n",  # no foreground group
            shell + "250 1 200 200 /usr/bin/java\n",  # unrelated
            shell + "250 240 200 200 /usr/bin/java\n",  # incomplete tree
            shell + "250 240 200 200 /usr/bin/java\n240 250 200 200 bash\n",  # cycle
            shell + java + "251 200 200 200 /usr/bin/java\n",  # ambiguous
        ):
            with self.subTest(processes=processes):
                (self.root / "processes").write_text(processes)
                self.assertIn("0/1 sent", self.interactive("cmd", keys=b"y\n", status=1))
                self.assertFalse(self.received.exists())

    def test_check_only_inspects_the_console_without_reading_a_batch(self):
        (self.root / "processes").write_text(
            "250 200 200 200 /usr/bin/java\n200 100 200 200 bash\n100 23 100 200 -zsh\n")
        output = self.run_cli("--check")
        self.assertIn("mcserver", output)
        self.assertIn("%17", output)
        self.assertIn("Nothing sent", output)
        self.assertEqual((self.root / "calls").read_text(), "list-panes\ncapture-pane\n")
        (self.root / "busy").touch()
        self.assertIn("empty prompt", self.run_cli("--check", status=1))
        self.run_cli("--check", "cmd", status=1)
        self.assertFalse(self.received.exists())
        self.assertFalse((self.server / ".1MB-masscmd.lock").exists())

    def test_partial_batch_stops_at_the_first_uncertain_line(self):
        (self.server / "commands.txt").write_text("list\n# skip\nsay two\nsay three\n")
        for marker in ("fail-second", "replaced"):
            with self.subTest(marker=marker):
                (self.root / marker).touch()
                output = self.interactive("cmd", keys=b"yes\n", status=1)
                self.assertIn("1/3 sent", output)
                self.assertIn("line 3", output)
                self.assertNotIn("Sent 3/3", output)
                self.assertEqual(self.received.read_bytes(), b"list\r")
                (self.root / marker).unlink()
                self.received.unlink()

    def test_concurrent_batches_are_blocked_and_interrupt_releases_lock(self):
        (self.server / "commands.txt").write_text("list\ntps\n")
        (self.server / "banlist.txt").write_text(".Alex\n")
        hold = self.root / "hold"
        hold.touch()
        master, slave = pty.openpty()
        try:
            proc = subprocess.Popen([self.script, "cmd"], cwd=self.root, env=self.env,
                                    stdin=slave, stdout=subprocess.PIPE,
                                    stderr=subprocess.STDOUT, text=True)
            try:
                os.write(master, b"y\n")
                for _ in range(100):
                    if (self.root / "delays").exists():
                        break
                    time.sleep(0.03)
                self.assertEqual(self.received.read_bytes(), b"list\r")
                self.assertIn("already running", self.interactive("ban", keys=b"y\n", status=1))
                self.assertEqual(self.received.read_bytes(), b"list\r")
                proc.send_signal(signal.SIGINT)
                hold.unlink()
                output, _ = proc.communicate(timeout=3)
                self.assertEqual(proc.returncode, 130, output)
                self.assertIn("1/2 sent", output)
            finally:
                hold.unlink(missing_ok=True)
                if proc.poll() is None:
                    proc.kill()
                    proc.communicate(timeout=3)
        finally:
            os.close(master)
            os.close(slave)
        self.interactive(keys=b"ban\ny\n")
        self.assertIn(b"list\rcmi ban .Alex ", self.received.read_bytes())

    def test_exact_session_idle_java_and_safe_pane_required(self):
        (self.server / "commands.txt").write_text("list\n")
        for marker in ("missing", "no-java", "busy"):
            (self.root / marker).touch()
            self.interactive("cmd", keys=b"y\n", status=1)
            (self.root / marker).unlink()
        normal = f"mcserver|23|%17|100|/dev/ttys099|0|0|0|0|6|2|{self.server}\n"
        for panes in (normal.replace("mcserver", "mcserver-old"),
                      normal.replace(str(self.server), str(self.root)),
                      normal + normal.replace("%17", "%22"),
                      *(normal.replace("|0|0|0|0|", flags) for flags in
                        ("|1|0|0|0|", "|0|1|0|0|", "|0|0|1|0|", "|0|0|0|1|"))):
            with self.subTest(panes=panes):
                (self.root / "panes").write_text(panes)
                self.interactive("cmd", keys=b"y\n", status=1)
        self.assertFalse(self.received.exists())

    def test_preview_cancel_help_and_unverified_targets_never_contact_tmux(self):
        path = self.server / "commands.txt"
        path.write_text("list\n")
        self.run_cli("cmd", "--dry-run")
        self.interactive("cmd", keys=b"no\n")
        self.interactive("cmd", keys=b"\x04")
        self.assertIn("commands.txt", self.interactive(keys=b"--help\n"))
        self.interactive(keys=b"q\n")
        self.assertIn("confirmation", self.run_cli("cmd", status=1))
        path.write_text("list\nlp user .Missing permission set here true\n")
        error = self.interactive("cmd", keys=b"y\n", status=1)
        self.assertIn("line 2", error)
        self.assertNotIn("[y/N]", error)
        self.assertFalse((self.root / "calls").exists())
        self.assertFalse(self.received.exists())

    def test_expired_paper_cache_alone_cannot_authorize_a_user_command(self):
        cache = [{"name": "Alex", "uuid": JAVA, "expiresOn": "2023-01-01 10:00:00 +0000"}]
        (self.server / "usercache.json").write_text(json.dumps(cache))
        (self.server / "commands.txt").write_text("lp user Alex parent set vip\n")
        self.assertIn("line 1", self.run_cli("cmd", "--dry-run", status=1))
        self.cmi(("Alex", JAVA, "", 0))
        self.assertIn(f"user {JAVA} parent set vip", self.run_cli("cmd", "--dry-run"))

    def test_preview_keeps_explicit_uuid_lines_compact_and_confirms_counts(self):
        (self.server / "commands.txt").write_text(f"lp user {JAVA} parent set vip\n")
        output = self.interactive(keys=b"\nn\n")
        self.assertIn("1 command,", output)
        self.assertEqual(output.count(JAVA), 1)
        self.assertIn("Send 1 command to mcserver? [y/N]", output)
        (self.server / "banlist.txt").write_text(".Alex\nBob\n")
        self.assertIn("Send 2 bans to mcserver? [y/N]", self.interactive(keys=b"ban\nn\n"))
        self.assertIn("1.0.1", self.run_cli("--version"))

    def test_quoted_luckperms_tokens_cannot_bypass_resolution(self):
        self.cache(("Kate", JAVA), (".Alex", BEDROCK))
        path = self.server / "commands.txt"
        path.write_text('lp "user" ".Alex" "clone" Kate\nlp u Kate meta set x ".Alex"\n')
        text = self.run_cli("cmd", "--dry-run")
        self.assertIn(f'lp "user" {BEDROCK} "clone" {JAVA}', text)
        self.assertIn(f'lp u {JAVA} meta set x ".Alex"', text)
        for recipient in ("Kate", "Kate\u00a0extra", '"Kate Other"'):
            path.write_text(f"lp user {recipient} promote vip\n")
            self.assertIn("line 1", self.run_cli("cmd", "--dry-run", status=1))

    def test_incompatible_database_is_never_silently_ignored(self):
        self.cache(("Alex", JAVA))
        path = self.server / "commands.txt"
        path.write_text("lp user Alex parent add vip\n")
        db = self.server / "plugins/CMI/cmi.sqlite.db"
        db.parent.mkdir(parents=True)
        con = sqlite3.connect(db)
        try:
            con.execute("CREATE TABLE users(nickName TEXT, id TEXT)")
        finally:
            con.close()
        self.assertIn("schema", self.run_cli("cmd", "--dry-run", status=1))
        db.write_bytes(b"not sqlite")
        self.run_cli("cmd", "--dry-run", status=1)
        path.write_text("lp group default permission set test.demo true\n")
        self.assertIn("1 | lp group", self.run_cli("cmd", "--dry-run"))

    def test_one_preview_reports_every_unknown_or_ambiguous_name(self):
        self.cmi(("Alex", JAVA, "", 0), ("ALEX", BEDROCK, "", 0))
        data = "list\nlp user .Missing parent add vip\nlp user Alex info\nlp user Other promote vip\n"
        (self.server / "commands.txt").write_text(data)
        error = self.run_cli("cmd", "--dry-run", status=1)
        for word in (".Missing", "Alex", "Other", "line 2", "line 3", "line 4"):
            self.assertIn(word, error)
        self.assertNotIn("1 | list", error)

    def test_confirmed_bans_identify_each_target_and_keep_the_input(self):
        path = self.server / "banlist.txt"
        path.write_text("# test\n.Alex\n.alex\nBob\n")
        original = path.read_bytes()
        output = self.interactive("ban", "--reason", "Example", keys=b"Y\n")
        self.assertIn("Sent ban command for .Alex", output)
        self.assertIn("Sent ban command for Bob", output)
        self.assertEqual(self.received.read_bytes(), b"cmi ban .Alex Example -s\rcmi ban Bob Example -s\r")
        self.assertEqual((self.root / "delays").read_text(), "3\n")
        self.assertEqual(path.read_bytes(), original)

    def test_large_batch_resolves_every_name_once_and_preserves_every_command(self):
        rows = [(f"Test{i}", f"{i:032x}", "", 0) for i in range(1, 1002)]
        self.cmi(*rows)
        self.cache(*[(name, uid) for name, uid, _, _ in rows])
        text = "".join(f"lp user {name} info\n" for name, _, _, _ in rows)
        (self.server / "commands.txt").write_text(text + "lp user Test1 info\n")
        preview = self.run_cli("cmd", "--dry-run")
        self.assertIn("1002 commands", preview)
        self.assertIn("1001 | lp user 00000000-0000-0000-0000-0000000003e9 info", preview)
        self.assertEqual(preview.count("lp user 00000000-0000-0000-0000-000000000001 info"), 2)

    def test_missing_sleep_blocks_before_any_send(self):
        (self.server / "commands.txt").write_text("list\ntps\n")
        tools = self.root / "bin"
        (tools / "sleep").unlink()
        for name in ("bash", "python3", "mkdir", "rmdir", "dirname", "awk"):
            (tools / name).symlink_to(shutil.which(name))
        self.env["PATH"] = str(tools)
        error = self.interactive("cmd", keys=b"yes\n", status=1)
        self.assertIn("sleep", error)
        self.assertFalse(self.received.exists())


if __name__ == "__main__":
    unittest.main(verbosity=2)
