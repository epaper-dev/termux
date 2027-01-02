"""Tests for the backups of what root commands change (run: python3 -I -m unittest).

termux/lib/rootbridge-rootbackup.py reads the files from the command; termux/lib/rootbridge-rootbackup.sh saves and
restores them (here as the current user, on Android as root).
"""
import os
import re
import shutil
import stat
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
LIB = os.path.join(HERE, "..", "termux", "lib")
ANALYZER = os.path.join(LIB, "rootbridge-rootbackup.py")
with open(os.path.join(LIB, "rootbridge-rootbackup.sh"), encoding="utf-8") as f:
    SCRIPT = f.read()


def marked_plan(command):
    r = subprocess.run([sys.executable, "-I", ANALYZER], input=command, capture_output=True, text=True, check=True)
    return r.stdout.splitlines()


def plan(command):
    """marked_plan without the marks of what only a link of the command leads to."""
    return [re.sub(r"^\?\t", "", line) for line in marked_plan(command)]


class TestFiles(unittest.TestCase):
    def check(self, expected, *commands):
        for command in commands:
            with self.subTest(command=command):
                self.assertEqual(plan(command), expected)

    def test_reading_changes_nothing(self):
        self.check(["ok"], "awk -F: '{print $1}' /data/x", "xxd /data/x", "sort -u /data/x", "logcat -d")
        self.check(["ok"],
                   "ls -l /data/data", "cat /system/etc/hosts 2>/dev/null | grep x > /dev/null", "getprop ro.x",
                   "find / -name '*.apk'", "settings get global x", "pm list packages", "command -v su",
                   "dumpsys battery | grep level 2>&1", "sed -n 1p /data/x", "mount", "am force-stop com.x",
                   "if [ -f /x ]; then cat /x; fi", "mkdir -p /data/local/tmp/new")

    def test_redirections_and_editors(self):
        # what writes through a link there ...
        self.check(["ok", "F /system/etc/hosts"],
                   "echo '1.2.3.4 x' >> /system/etc/hosts", "printf x>/system/etc/hosts",
                   "echo x | tee -a /system/etc/hosts", "env A=1 busybox truncate -s 0 /system/etc/hosts",
                   "sed --follow-symlinks -i s/a/b/ /system/etc/hosts", "> /system/etc/hosts")
        # ... and what replaces or removes the link itself
        self.check(["ok", "f /system/etc/hosts"],
                   "sed -i 's/a/b/' /system/etc/hosts", "sed -n -i -e s/a/b/ /system/etc/hosts",
                   "nohup timeout 5 rm -f /system/etc/hosts", "su -c 'rm /system/etc/hosts'",
                   "cd /system/etc && rm hosts", "cat <(rm /system/etc/hosts)")
        self.check(["ok", "f /data/a", "f /data/b"], "rm -rf /data/a /data/b", "rm /data/a \\\n /data/b")
        self.check(["ok", "f /data/local/tmp/*"], "rm -rf /data/local/tmp/*")
        self.check(["ok", "f /data/x", "f /data/x.bak"], "sed -i.bak s/a/b/ /data/x", "sed --in-place=.bak s/a/b/ /data/x")
        self.check(["ok", "f /data/x"], "sed -i --expression=s/a/b/ /data/x", "sed -i -es/a/b/ /data/x")
        self.check(["ok", "f /data/d"], "rmdir /data/d")
        # touch sets the times of a file that is there, which no backup keeps; rmdir -p removes folders it does not name
        self.check(["unclear"], "touch /data/x", "touch -c /data/x")
        self.check(["unclear", "f /data/a/b"], "rmdir -p /data/a/b", "rmdir --parents /data/a/b")
        self.check(["ok", "f /sdcard/"], "rm -rf /sdcard/", "cd /sdcard && rm -r /sdcard//")

    def test_copy_and_move(self):
        self.check(["ok", "N /system/etc/hosts", "C /system/etc/hosts\t/sdcard/new"],
                   "cp /sdcard/new /system/etc/hosts")
        self.check(["ok", "N /data/d", "C /data/d\t/s/a", "C /data/d\t/s/b"],
                   "cp -r /s/a /s/b /data/d", "cp -t /data/d /s/a /s/b", "cd /s && cp a b /data/d")
        # a relative name in an unknown folder still counts
        self.check(["ok", "N /data/d", "C /data/d\t/a", "C /data/d\t/b"], "cp a b /data/d")
        self.check(["ok", "n /data/d", "c /data/d\t/s/a"], "install -m 644 /s/a /data/d")
        self.check(["ok", "n /data/d", "c /data/d\t/s/x"], "ln -sf /s/x /data/d")
        # -n: a link to a folder there is replaced itself (a real folder still takes the link in)
        self.check(["ok", "l /data/d", "n /data/d", "c /data/d\t/s/x"], "ln -sfn /s/x /data/d", "ln -s -f -n /s/x /data/d")
        self.check(["ok", "l /data/d", "n /data/d"], "ln -sT /s/x /data/d")
        self.check(["ok", "f /data/a", "v /data/b\t/data/a", "l /data/b", "n /data/b"], "mv -T /data/a /data/b")
        self.check(["ok", "f /data/a", "v /data/b\t/data/a", "n /data/b", "c /data/b\t/data/a"], "mv /data/a /data/b")
        # a pattern is expanded by the script, as are the contents of a folder
        self.check(["ok", "N /data/d", "C /data/d\t/sdcard/new/*"],
                   "cp /sdcard/new/* /data/d", "cd /sdcard && cp new/* /data/d")
        self.check(["ok", "N /data/d", "C /data/d\t/sdcard/new/*", "C /data/d\t/sdcard/new/.*"],
                   "cp -r /sdcard/new/. /data/d")
        self.check(["unclear", "N /data/d"], "cp *.so /data/d")
        # the forms of -t, and an attached value that only looks like it
        self.check(["ok", "N /data/d", "C /data/d\t/s/a"], "cp -t/data/d /s/a", "cp --target-directory /data/d /s/a",
                   "cp --target-directory=/data/d /s/a", "cp -rt /data/d /s/a")
        self.check(["ok", "n /data/d", "c /data/d\t/s/a"], "install -oroot -groot /s/a /data/d")
        # the destination itself
        self.check(["ok", "N /data/d", "C /data/d\t/sdcard/new/*", "C /data/d\t/sdcard/new/.*"],
                   "cp -rT /sdcard/new /data/d")
        self.check(["ok", "m /data/d"], "install -d -m 700 /data/d")
        self.check(["unclear", "N /data/d", "C /data/d\t/c"], "cp --parents a/b/c /data/d")

    def test_owner_and_mode(self):
        self.check(["ok", "m /data/x"], "chmod 644 /data/x", "chmod -x /data/x", "chown root:root /data/x",
                   "chcon u:object_r:shell_data_file:s0 /data/x", "chcon -t shell_data_file /data/x",
                   "chcon -tshell_data_file /data/x")
        self.check(["ok", "r /data/x"], "chmod -R 755 /data/x", "chown -R 0:0 /data/x", "restorecon -R /data/x")

    def test_folder(self):
        self.check(["ok", "f /data/a/x"], "cd /data/a && (cd /data/b); rm x", "cd /data/a && echo $(id) && rm x")
        self.check(["unclear"], "rm x", "cd \"$HOME\" && rm x", "cd .. && rm x")
        # a cd that may not have run: the file may lie elsewhere
        self.check(["unclear"], "cd /data/a || cd /data/b; rm x", "[ -d /data/a ] && cd /data/a; rm x",
                   "if false; then cd /data/a; fi; rm x", "true && cd /data/a && rm x")
        # after ; or a line break the cd may have failed: unclear, though || exit or set -e would stop it
        self.check(["unclear"], "cd /data/a || exit 1; rm x", "set -e; cd /data/a; rm x")

    def test_unclear(self):
        self.check(["unclear"],
                   "sh /sdcard/s.sh", "settings put global a 1", "setprop a b", "pm clear com.x",
                   "find /data -name x -delete", "eval \"$cmd\"", "rm \"$F\"", "for f in /a/*; do rm \"$f\"; done",
                   "python3 -c 'open(1)'", "xargs rm < /data/list", "dd if=/sdcard/i of=/dev/block/by-name/boot",
                   "rm ~/x", "rm /data/a/../b", "echo 'open", "sort -uo /data/x /data/x", "xxd -r - /data/x",
                   "awk -fx.awk /data/x", "logcat -f/data/x", "sed -n 's/a/b/w /data/x' /data/y",
                   "sed -e '1w /data/x' /data/y")
        self.check(["unclear", "f /data/a"], "rm /data/a && sh x.sh", "rm /data/a 'open",
                   "rm /data/a `id`", "echo \"$(true)\"; rm /data/a")

    def test_comments(self):
        self.check(["ok", "f /data/x"], "rm /data/x # not /data", "# don't touch /data\nrm /data/x",
                   "rm /data/x;#rm /data", "su -c 'rm /data/x # /data'")
        self.check(["ok", "f /data/a#b", "f /data/# c"], "rm /data/a#b '/data/# c'")

    def test_quoted_names_are_no_patterns(self):
        self.check(["ok", "f /data/report[[]1].pdf"], "rm '/data/report[1].pdf'", 'rm "/data/report[1].pdf"',
                   r"rm /data/report\[1].pdf", "su -c \"rm '/data/report[1].pdf'\"")
        self.check(["ok", "f /data/a[*][?]"], "rm '/data/a*?'")
        self.check(["ok", "f /data/*"], "rm /data/*", "su -c 'rm /data/*'")

    def test_kernel_files_are_unclear(self):
        self.check(["unclear"], "echo 1 > /sys/class/backlight/x/brightness", "echo 0 | tee /proc/sys/vm/swappiness")

    def test_restorecon_is_recursive_only_with_the_option(self):
        self.check(["ok", "m /data/d"], "restorecon /data/d")
        self.check(["ok", "r /data/d"], "restorecon -R /data/d", "restorecon -r /data/d")

    def test_copy_that_keeps_attributes_saves_the_folder_itself(self):
        self.check(["ok", "m /data/d", "N /data/d", "C /data/d\t/s/*", "C /data/d\t/s/.*"], "cp -a /s/. /data/d")
        self.check(["ok", "N /data/d", "C /data/d\t/s/x"], "cp /s/x /data/d")

    def test_a_quoted_operator_is_no_operator(self):
        self.check(["ok"], "grep -F '>' /data/local/tmp/trace.log", 'grep ">" /data/x', "grep a\\>b /data/x",
                   "grep -e '; rm /data/x' /data/y", "echo 'a|b'")
        self.check(["ok", "f /data/a>b"], "rm '/data/a>b'")
        self.check(["ok", "f /data/x"], "grep '>' /data/y && rm /data/x")
        self.check(["unclear"], "sed -n 'p;w out' /data/x")
        self.check(["unclear", "F /data/x"], 'bash -c "echo $(date) > /data/x"')   # inside the quotes, the shell still runs

    def test_a_number_is_a_file_descriptor_only_next_to_the_operator(self):
        self.check(["ok", "f /data/local/tmp/123"], "cd /data/local/tmp && rm 123 >/dev/null", "cd /data/local/tmp && rm 123 > /dev/null")
        self.check(["ok", "f /data/x"], "rm /data/x 2>/dev/null", "rm /data/x 2>&1", "rm /data/x 2> /dev/null", "2>/dev/null rm /data/x")
        self.check(["ok", "F /data/out", "f /data/x"], "rm /data/x 2>/data/out")

    def test_a_copy_after_a_write_may_find_what_that_wrote(self):
        # cp /s/a /stage && cp /stage/* /data/d: /stage/* matches what the first cp puts there
        self.check(["unclear", "N /stage", "C /stage\t/s/a", "N /data/d", "C /data/d\t/stage/*"],
                   "cp /s/a /stage && cp /stage/* /data/d")
        self.check(["ok", "N /stage", "C /stage\t/s/a", "N /data/d", "C /data/d\t/stage/a"],
                   "cp /s/a /stage && cp /stage/a /data/d")
        self.check(["ok", "N /data/d", "C /data/d\t/stage/*"], "cd /stage && cp /stage/* /data/d")

    def test_a_write_through_a_link_of_the_command_names_the_file_behind_it(self):
        # before the command runs /data/l leads to another file, or to none
        self.check(["ok", "l /data/l", "n /data/l", "F /s/new"],
                   "ln -sfnT /s/new /data/l && echo x > /data/l")
        for command, line in (("ln -sf /s/new /data/l; echo x >> /data/l", "F /s/new"),
                              ("ln -sfn /s/dir /data/l\necho x > /data/l/conf", "F /s/dir/conf"),
                              ("ln -sfn dir /data/l && echo x > /data/l/conf", "F /data/dir/conf"),
                              ("ln -sfn /s/dir /data/l && rm -r /data/l/", "f /s/dir/"),
                              ("ln -sfn /s/dir /data/l && rm /data/l/x", "f /s/dir/x"),
                              ("ln -sfn /s/dir /data/l && chmod -R 700 /data/l", "r /s/dir"),
                              ("ln -s /s/conf /data/d/ && chmod 600 /data/d/conf", "m /s/conf"),
                              ("ln -s -t /data/d /s/a /s/b && cp /x/b /data/d/b", "N /s/b"),
                              ("ln -s /s/conf /data/d/ && cp /x/conf /data/d", "N /s/conf"),
                              ("ln -s /s/a.conf /data/d/ && cp /x/a* /data/d", "N /s/a.conf"),
                              ("cd /data && ln -s /s/conf && tee /data/conf", "F /s/conf"),
                              ("ln -sfn /s/dir /data/l && cp /x/a /data/l", "C /s/dir\t/x/a"),
                              ("ln -sfn /s/dir /data/l && mv /x/a /data/l", "c /s/dir\t/x/a"),
                              ("ln -s /s/a /data/d/ && mv /x/a /data/d", "V /s/a\t/data/d\t/x/a"),
                              ("ln -sfn /s/dir /data/l && mv /x/a /data/l", "v /s/dir\t/x/a"),
                              ("cd /x && ln -st /data d/a && echo x > /data/a", "F /data/d/a"),
                              ("cd /data && ln -sr conf d/l && echo x > d/l", "F /data/conf"),
                              ("ln -s /s/new /data/t && mv -T /data/t /data/l && echo x > /data/l/conf", "F /s/new/conf"),
                              ("ln -s /s/one /data/a; ln -sT /data/a /data/b; echo x > /data/b", "F /s/one"),
                              ("ln /s/a /data/hard && echo x > /data/hard", "F /s/a"), ("cp -s /s/a /data/l && echo x > /data/l", "F /s/a"),
                              ("ln -s /s/* /data/d/ && echo x > /data/d/conf", "F /s/conf"), ("ln -s /s/a /data/d/ && chmod 600 /data/d/*", "m /s/a"),
                              ("su -c 'ln -sfn /s/dir /data/l; echo x > /data/l/conf'", "F /s/dir/conf"),
                              ("ln -s /s/a '/data/l*' && echo x > '/data/l*'", "F /s/a"),
                              ("ln -sfT /s/a /data/.a && chmod 600 /data/.*", "m /s/a"),
                              ("ln -s /s/*.log /data/d/ && truncate -s 0 /data/d/*", "F /s/*.log"),
                              ("ln -s /s/* /data/d/ && truncate -s 0 /data/d/*.log", "F /s/*.log"),
                              ("ln -s /s/*.log /data/d/ && cp /x/* /data/d/", "C /s\t/x/*.log"),
                              ("ln -s /s/*.log /data/d/ && mv /x/* /data/d/", "V /s/\t/data/d/\t/x/*.log"),
                              ("ln -s /s/a /s/c /data/d || cp /x/a /data/d/a", "N /s/a"),
                              ("ln -s /s/a /data/b || true; cp /x/a /data/b", "N /s/a")):
            with self.subTest(command=command):
                self.assertIn(line, [re.sub(r"^([-+][dDe] [^\t]*\t)+", "", found) for found in plan(command)])
                self.assertIn(plan(command)[0], ("ok", "unclear") if "/x/" in command and "*" in command else ("ok",))

    def test_a_pattern_of_links_names_no_other_file(self):
        self.assertNotIn("F /s/*", plan("ln -s /s/*.log /data/d/ && truncate -s 0 /data/d/*"))

    def test_a_link_whose_end_the_text_does_not_tell_is_unclear(self):
        for command in ("ln -sfn ../x /data/l && echo x > /data/l", "ln -s /data/l/x /data/l; echo x > /data/l/conf",
                        "cd \"$D\"; ln a /data/l; echo x > /data/l", "mkdir /data/l; ln -s /s/a /data/l; echo x > /data/l/a",
                        "rm -r /data/l; ln -s /s/a /data/l; echo x > /data/l"):
            with self.subTest(command=command):
                self.assertEqual(plan(command)[0], "unclear")
        self.assertEqual(plan("ln -sT /b /a; ln -sT /a /b; echo x > /a")[0], "ok")   # a circle ends
        self.assertEqual(plan("ln -s ../x /data/l")[0], "ok")
        self.assertIn("c /d\t/a/x", plan("ln -sfT /a /a && ln -sf /a/x /d"))   # in the folder /d, x is replaced all the same

    def test_where_ln_puts_a_link_is_a_condition(self):
        for command, line in (("ln -s /s /d && rm /d/x", "-d /d\tf /s/x"), ("ln -sfn /s /d && rm /d/x", "-D /d\tf /s/x"),
                              ("ln -s /s/a /d && echo x > /d/a", "+d /d\tF /s/a"), ("ln -s /s/a /d/ && echo x > /d/a", "F /s/a"),
                              ("ln -s /s /d && mv -T /d /e && rm /e/x", "-d /d\tf /s/x"),
                              ("ln -s /s '/d*' && rm '/d*/x'", "-d /d*\tf /s/x")):
            with self.subTest(command=command):
                self.assertIn(line, plan(command))

    def test_the_old_target_counts_only_when_it_can_still_be_written(self):
        for command, line, there in (("ln -sfT /s/n /d/l && echo x > /d/l", "F /d/l", False),
                                     ("ln -sfn /s/n /d/l && echo x > /d/l", "+D /d/l\tF /d/l", True),
                                     ("ln -sfn /s/n /d/l && echo x > /d/l", "F /d/l", False),
                                     ("true && ln -sfT /s/n /d/l && cat /x | tee /d/l", "F /d/l", False),
                                     ("ln -sfT /s/n /d/l && rm /d/l/x", "f /d/l/x", False),
                                     ("ln -sf /s/n /d/a && ln -sfT /s/n /d/l && cp /x/a /d/l", "C /d/l\t/x/a", False),
                                     ("ln -sf /s/a /d/ && cp /x/a /d", "C /d\t/x/a", False), ("ln -sf /s/a /d/ && cp /x/a /d", "c /d\t/x/a", True),
                                     ("ln -sf /s/a /d/ && cp /x/* /d", "C /d\t/x/*", True),
                                     ("ln -sf /s/a /d/ && mv /x/a /d", "-d /d\tv /d\t/x/a", True),
                                     ("ln -sfT /s/n /d/l; echo x > /d/l", "F /d/l", True),
                                     ("ln -sfT /s/n /d/t && cp -anT /d/t /d/l && echo x > /d/l", "F /d/l", True),
                                     ("ln -sfT /s/n /d/t && mv -nT /d/t /d/l && echo x > /d/l", "F /d/l", True),
                                     ("ln -siT /s/n /d/l && echo x > /d/l", "F /d/l", True),
                                     ("! ln -sfT /s/n /d/l && echo x > /d/l", "F /d/l", True),
                                     ("! ln -sfT /s/n /d/l || echo x > /d/l", "F /s/n", True),
                                     ("test -e /y ||\nln -sfT /s/n /d/l && echo x > /d/l", "F /d/l", True),
                                     ("ln -sfT /s/n /d/l | cat && echo x > /d/l", "F /d/l", True),
                                     ("test -e /y || ln -sfT /s/n /d/l && echo x > /d/l", "F /d/l", True),
                                     ("ln -sfT /s/n /d/l && false || echo x > /d/l", "F /d/l", True),
                                     ("ln -sfT /s/n /d/l && echo x > '/d/l' && echo x > /d/*", "F /d/*", True)):
            with self.subTest(command=command, line=line):
                self.assertEqual(line in plan(command), there)

    def test_a_link_that_a_later_one_replaces(self):
        first, second = "ln -sfT /s/big /d/l", "ln -sfT /s/new /d/l && echo x > /d/l"
        for command, there in ((first + " && cat /d/l && " + second, False), (first + "; " + second, False),
                               ("ln -sf /x/a /d/ && ln -sf /s/big /d/ && ln -sf /s/new/big /d/ && echo x > /d/big", False),
                               ("ln -sfn /s/big /d/l && " + second, False),
                               (first + " && ln -sfT /s/new /d/l; echo x > /d/l", True), (first + " && " + second + "; echo x > /d/l", True),
                               (first + " && ln -siT /s/new /d/l && echo x > /d/l", True),
                               (first + " && ln -sfT /s/new /d/other && echo x > /d/l", True),
                               (first + " && echo x > /d/l && " + second, True)):
            with self.subTest(command=command):
                out = plan(command)
                self.assertIn("F /s/new" if "/d/big" not in command else "F /s/new/big", out + ["F /s/new"] * ("/d/other" in command))
                self.assertEqual("F /s/big" in out, there)

    def test_ln_n_does_not_go_into_the_folder_behind_a_link(self):
        self.assertNotIn("c /s/big\t/s/new", plan("ln -sfT /s/big /d/l && ln -sfn /s/new /d/l"))
        self.assertIn("c /s/big\t/s/new", plan("ln -sfT /s/big /d/l && ln -sf /s/new /d/l"))

    def test_a_link_that_is_removed_leads_nowhere(self):
        for removed in ("rm -f /d/l", "unlink /d/l", "rm -rf /d"):
            self.assertNotIn("F /s/big", plan("ln -sfT /s/big /d/l && %s && echo x > /d/l" % removed))
        for command in ("rm -f /d/l;", "rm -i /d/l &&", "rm -r /d/l/ &&", "rm /d/lx &&", "! rm /d/l &&"):   # it may still be there
            self.assertIn("F /s/big", plan("ln -sfT /s/big /d/l && %s echo x > /d/l" % command))
        # when the first ln fails, /d/a is a folder and rm removes the link in there: /b/l still leads to the file
        self.assertIn("F /s/big", plan("ln -sfT /s/big /b/l; ln -sfT /b /d/a; rm /d/a/l && echo x > /b/l"))

    def test_only_what_a_new_link_leads_to_is_marked(self):
        for command, marked, unmarked in (("ln -sfT /s/n /d/l && echo x > /d/l", ["?\tF /s/n"], ["l /d/l"]),
                                          ("ln -sfn /s/n /d/l; echo x > /d/l", ["?\t-D /d/l\tF /s/n"], ["F /d/l"]),
                                          ("ln -sfT /s/n /d/l && echo x > /d/l && echo x > /s/n", ["?\tF /s/n"], ["F /s/n"]),
                                          ("ln -sfT /s /d/l && cp /x/a /d/l/", ["?\tN /s/", "?\tC /s\t/x/a"], []),
                                          ("ln -sfT /in /x/in && cp /x/in/a /d", [], ["C /d\t/in/a"]),
                                          ("ln -sfT /in /x/in && mv /x/in/a /d", ["?\tf /in/a"], ["c /d\t/in/a", "v /d\t/in/a"]),
                                          ("ln -sfT /s/a /d/a && mv /x/a /d", ["?\tV /s/a\t/d\t/x/a"], [])):
            with self.subTest(command=command):
                out = marked_plan(command)
                for line in marked + unmarked:
                    self.assertIn(line, out)
                self.assertFalse([line for line in out if line.startswith("?") and line[2:] in unmarked and line not in marked])

    def test_a_command_that_leaves_alone_what_is_there(self):
        # line: how the file behind the link is named, when it is written at last
        for command, line in (("ln -sT /s/big /x/l && cp -anT /x/l /d/l", "-e /d/l\tF /s/big"),
                              ("ln -sT /s/big /x/l && cp -an /x/l /d/", "-e /d/l\tF /s/big"),
                              ("ln -sT /s/big /x/l && mv -nT /x/l /d/l", "-e /d/l\tF /s/big"),
                              ("ln -sT /s/big /x/d/l && cp -rnT /x/d /d", "-e /d/l\tF /s/big"),
                              ("ln -sT /s/big /x/d/l && mv -nT /x/d /d", "-e /d\tF /s/big"),
                              ("ln -sT /s/big /d/l; true", "-e /d/l\tF /s/big"), ("ln -sfT /s/big /d/l; true", "F /s/big"),
                              ("ln -sT /s/big /d/l", "F /s/big"),   # then ln has not failed
                              ("ln -sfT /s/big /d/l; ln -sT /s/big /d/l; true", "F /s/big"),
                              ("ln -sT /s/big /d/l; ln -sfT /s/big /d/l; true", "F /s/big"),
                              ("ln -sT /s/big /x/l && rm -f /d/l && cp -anT /x/l /d/l", "F /s/big"),
                              ("ln -sT /s/big /x/l && rm -rf /d/* && cp -anT /x/l /d/l", "F /s/big"),
                              ("ln -sT /s/big /x/l && mv /d /e && cp -anT /x/l /d/l", "F /s/big"),
                              ("rm /d/l; ln -sT /s/big /d/l; true", "F /s/big"),
                              ("rm /d/other; ln -sT /s/big /d/l; true", "-e /d/l\tF /s/big")):
            with self.subTest(command=command):
                out = plan(command + " && echo x > /d/l")
                self.assertIn(line, out)
                self.assertEqual("F /s/big" in out, line == "F /s/big")

    def test_a_link_in_one_of_two_folders_is_not_sure(self):
        # when the first ln fails, /d/a is a folder and the second one makes its link there: /b/l is still the old file
        out = plan("ln -sfT /b /d/a; ln -sfT /s/n /d/a/l && echo x > /b/l")
        self.assertIn("F /b/l", out)
        self.assertIn("F /s/n", out)
        self.assertNotIn("F /b/l", plan("ln -sfT /b /d/a && ln -sfT /s/n /d/a/l && echo x > /b/l"))

    def test_a_pattern_reaches_a_link_only_with_a_source_of_its_name(self):
        out = plan("ln -sfT /s/big /d/a.log && cp /x/*.log /d")
        self.assertEqual(out[0], "unclear")
        self.assertEqual([line for line in out if line.endswith("N /s/big")], ["+e /x/a.log\tN /s/big"])
        self.assertIn("+e /x/a.log\tV /s/big\t/d\t/x/a.log", plan("ln -sfT /s/big /d/a.log && mv /x/*.log /d"))
        self.assertFalse([line for line in plan("ln -sfT /s/big /d/a.txt && cp /x/*.log /d") if "/s/big" in line and " /s/big" == line[-7:]])

    def test_a_source_behind_a_link_that_the_command_makes(self):
        out = plan("ln -sfT /sdcard/in /x/in && mv /x/in/a /d")
        for line in ("f /sdcard/in/a", "v /d\t/sdcard/in/a", "c /d\t/sdcard/in/a"):
            self.assertIn(line, out)
        self.assertNotIn("v /d\t/x/in/a", out)
        self.assertIn("C /d\t/sdcard/in/*", plan("ln -sfT /sdcard/in /x/in && cp /x/in/* /d"))

    def test_a_link_behind_a_link(self):
        for command, line in (("ln -sT /real /alias && ln -sT /t /alias/config && cp /src/config /alias", "N /t"),
                              ("ln -sT /real /alias && ln -sT /t /alias/config && echo x > /real/config", "F /t"),
                              ("ln -sT /real /alias && ln -s /s/t /alias/ && echo x > /alias/t", "F /s/t"),
                              ("ln -sfT /real /alias; ln -sfT t /alias/config; echo x > /alias/config", "F /real/t"),
                              ("ln -sn /real /alias && ln -sT /t /alias/config && echo x > /alias/config", "-D /alias\tF /t")):
            with self.subTest(command=command):
                out = plan(command)
                self.assertEqual(out[0], "ok")
                self.assertIn(line, out)

    def test_a_folder_takes_its_links_along(self):
        for command, line in (("mv -T /stage /live && echo x > /live/conf", "F /t"), ("mv /stage /live/ && echo x > /live/stage/conf", "F /t"),
                              ("mv -T /stage /live/ && echo x > /live/conf", "F /t"),
                              ("cp -r /stage/. /live && echo x > /live/conf", "F /t"), ("cp -a /stage/* /live/ && echo x > /live/conf", "F /t")):
            with self.subTest(command=command):
                self.assertIn(line, plan("ln -sT /t /stage/conf && " + command))
        self.assertNotIn("F /t", plan("ln -sT /t /stage/conf && cp -a /stage/* /live/ && echo x > /live/other"))
        self.assertEqual(plan("ln -sT /t /stage/conf && mv /stage /live && echo x > /live/conf")[0], "unclear")
        self.assertEqual(plan("ln -sT /t /stage/conf && mv /stage /live")[0], "ok")

    def test_a_link_in_a_folder_that_is_copied_over(self):
        link = "ln -sfT /real.conf /live/tree/sub/conf && "
        for command, line in (("ln -sfT /live /alias && " + link + "cp -R /stage/tree /alias", "+e /stage/tree/sub/conf\tN /real.conf"),
                              (link + "cp -r /stage/* /live", "N /real.conf"),
                              (link + "cp -rT /stage/tree /live/tree", "N /real.conf"),
                              (link + "cp -a /stage/other/. /live/tree/", "N /real.conf"),
                              ("cp -r /x /stage/tree; " + link + "cp -r /stage/tree /live/", "N /real.conf"),
                              ("ln -sf /s/* /live/tree/sub/ && cp -r /stage/tree /live/", "C /s\t/stage/tree/sub/*"),
                              (link + "mv /stage/tree /live/", "V /real.conf\t/live/\t/stage/tree/sub/conf"),
                              (link + "mv -T /stage/tree /live/tree", "V /real.conf\t/live\t/stage/tree/sub/conf")):
            with self.subTest(command=command):
                self.assertIn(line, plan(command))
        for command in ("cp /stage/tree /live/", "cp -r /stage/other /live/", "cp -rn /stage/tree /live/"):
            with self.subTest(command=command):
                self.assertFalse([line for line in plan(link + command) if line.endswith("/real.conf") and "e /live" not in line])

    def test_a_folder_that_a_command_before_ln_may_have_made(self):
        for command in ("cp -rn /template /stage", "mkdir /stage", "mount /dev/block/x /stage"):
            with self.subTest(command=command):
                self.assertEqual(plan(command + " && ln -s /config/live.conf /stage && echo x > /stage/live.conf")[0], "unclear")

    def test_only_a_copy_that_keeps_links_takes_one_along(self):
        for options, kept in (("", False), ("-f", False), ("-rL", False), ("-p", False), ("-La", True), ("-a", True), ("-P", True), ("-r", True)):
            with self.subTest(options=options):
                self.assertEqual("F /s/a" in plan("ln -sT /s/a /d/l && cp %s /d/l /e/ && echo x > /e/l" % options), kept)

    def test_a_link_that_nothing_writes_through(self):
        for command in ("ln -sfn /s/new /data/l && ls /data/l/", "ln -sfn /s/new /data/l && cat /data/l > /data/out",
                        "echo x > /data/l && ln -sfn /s/new /data/l", "ln -s /s/new /data/l && rm /data/l",
                        "ln -s /s/a /data/bin/ && chmod 755 /data/bin/b", "ln -s /s/new /data/l && echo x > /data/lx",
                        "ln -s /s/a /data/l || cp /x/a /data/l", "ln -s /s/a /data/l || echo x > /data/l",
                        "ln -s /s/a '/data/l*' && echo x > /data/lx",
                        "ln -sfT /s/a.log /data/.a.log && truncate -s 0 /data/*.log", "ln -s /s/* /data/ && echo x > /data/.a"):
            with self.subTest(command=command):
                out = plan(command)
                self.assertEqual((out[0], [line for line in out if re.match("[^cv] /s/", line)]), ("ok", []))

    def test_no_clobber_overwrites_nothing(self):
        self.check(["ok"], "cp -n /s/a /data/d", "cp --no-clobber /s/a /data/d", "cp -rn /s/a /s/b /data/d")
        self.check(["ok", "f /s/a"], "mv -n /s/a /data/d")
        self.check(["ok", "N /data/d", "C /data/d\t/s/a"], "cp /s/a /data/d")   # not -n: the n of -oroot and the like
        self.check(["ok", "n /data/d", "c /data/d\t/s/a"], "install -oroot /s/a /data/d")

    def test_cd_counts_only_before_and(self):
        self.check(["ok", "f /s/x"], "cd /s && rm x")
        self.check(["ok", "f /x"], "cd /s; rm /x")
        self.check(["unclear"], "cd /s; rm x", "cd /s\nrm x", "(cd /s; rm x)")
        # a failed cd leaves the command after || in the folder before
        self.check(["unclear"], "cd /s && update || rm old.conf")
        self.check(["ok", "f /s/x"], "cd /s && rm x && ls")

    def test_owner_of_a_link_itself_is_unclear(self):
        self.check(["unclear", "m /data/l"], "chown -h root /data/l", "chgrp --no-dereference root /data/l")
        self.check(["ok", "m /data/l"], "chown root /data/l")

    def test_here_document(self):
        # the lines of the here-document are no commands (and may hold quotes that do not close)
        self.check(["unclear", "F /data/x"],
                   "cat > /data/x <<'EOF'\nit's\nrm -rf /data\nEOF", "cat <<EOF >/data/x\nrm /y\nEOF",
                   "su -c 'cat > /data/x <<E\nrm /y\nE'")


class TestScript(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.d = os.path.realpath(tmp.name)
        self.base = os.path.join(self.d, "adb", "backups")

    def path(self, name):
        return os.path.join(self.d, name)

    def write(self, name, text, mode=0o644):
        os.makedirs(os.path.dirname(self.path(name)), exist_ok=True)
        with open(self.path(name), "w", encoding="utf-8") as f:
            f.write(text)
        os.chmod(self.path(name), mode)

    def read(self, name):
        with open(self.path(name), encoding="utf-8") as f:
            return f.read()

    def script(self, *lines, env=None):
        r = subprocess.run(["sh", "-c", SCRIPT], input="".join(line + "\n" for line in lines), capture_output=True,
                           text=True, env=env, timeout=120)   # a hang must fail the test, not stop the whole run
        return r.returncode, r.stdout

    def save(self, command, *targets, env=None):
        return self.script("save", self.base, *targets, "", command, env=env)

    def backup_in(self, command, env, *targets):
        """backup, with an environment of its own."""
        code, out = self.save(command, *targets, env=env)
        self.assertEqual(code, 0, out)
        return out.split()[1]

    def backup(self, command, *targets):
        """save, and the id of the backup."""
        code, out = self.save(command, *targets)
        self.assertEqual(code, 0, out)
        self.assertTrue(out.startswith("rootbackup "), out)
        return out.split()[1]

    def test_save_and_restore(self):
        self.write("sys/hosts", "old hosts\n", 0o640)
        self.write("sys/dir/a", "a\n")
        self.write("sys/name with space", "space\n")
        os.symlink("hosts", self.path("sys/link"))
        self.write("sys/trail ", "t\n", 0o640)
        backup = self.backup("rm -r ...", "F " + self.path("sys/link"), "f " + self.path("sys/d*"),
                             "f " + self.path("sys/name with space"), "f " + self.path("sys/trail "),
                             "f " + self.path("sys/new"))
        os.chmod(self.path("sys/trail "), 0o600)

        os.remove(self.path("sys/link"))
        self.write("sys/hosts", "new\n", 0o600)
        os.remove(self.path("sys/dir/a"))
        os.rmdir(self.path("sys/dir"))
        self.write("sys/name with space", "changed\n")

        self.assertIn(backup + "  rm -r ...", self.script("list", self.base)[1])
        shown = self.script("show", self.base, backup)[1]
        for name in ("sys/hosts", "sys/link", "sys/dir/a", "sys/name with space"):
            self.assertIn(self.path(name), shown)

        code, out = self.script("restore", self.base, backup)
        self.assertEqual(code, 0, out)
        self.assertEqual(self.read("sys/hosts"), "old hosts\n")
        self.assertEqual(stat.S_IMODE(os.stat(self.path("sys/hosts")).st_mode), 0o640)
        self.assertEqual(os.readlink(self.path("sys/link")), "hosts")
        self.assertEqual(self.read("sys/dir/a"), "a\n")
        self.assertEqual(self.read("sys/name with space"), "space\n")
        self.assertEqual(stat.S_IMODE(os.stat(self.path("sys/trail ")).st_mode), 0o640)
        # what was there before the restore is a backup of its own
        self.assertIn("root-restore " + backup, self.script("list", self.base)[1])

    def test_a_removed_link_is_saved_without_its_target(self):
        self.write("target", "one\n")
        os.symlink("target", self.path("link"))
        backup = self.backup("rm link", "f " + self.path("link"))
        os.remove(self.path("link"))
        self.write("target", "edited later\n")
        self.assertEqual(self.script("restore", self.base, backup)[0], 0)
        self.assertEqual(os.readlink(self.path("link")), "target")
        self.assertEqual(self.read("target"), "edited later\n")

    def test_restore_saves_what_it_writes_over_although_a_link_has_moved(self):
        self.write("d1/f", "saved\n")
        self.write("d2/f", "other\n")
        os.symlink("d1", self.path("alias"))
        backup = self.backup("x", "F " + self.path("alias/f"))
        os.remove(self.path("alias"))
        os.symlink("d2", self.path("alias"))
        self.write("d1/f", "newer\n")
        code, out = self.script("restore", self.base, backup)
        self.assertEqual(code, 0, out)
        self.assertEqual(self.read("d1/f"), "saved\n")
        before = out.split("vorher gesichert: ")[1].split()[0]
        self.assertEqual(self.script("restore", self.base, before)[0], 0)
        self.assertEqual(self.read("d1/f"), "newer\n")

    def test_folders_that_are_links_are_saved_where_the_file_is(self):
        self.write("real/f", "one\n")
        os.symlink("real", self.path("alias"))
        backup = self.backup("x", "f " + self.path("alias/f"))
        self.write("real/f", "two\n")
        self.assertEqual(self.script("restore", self.base, backup)[0], 0)
        self.assertEqual(self.read("real/f"), "one\n")
        self.assertTrue(os.path.islink(self.path("alias")))

    def test_no_restore_through_a_new_link(self):
        self.write("d/f", "saved\n")
        self.write("elsewhere/f", "keep\n")
        backup = self.backup("x", "f " + self.path("d/f"))
        os.remove(self.path("d/f"))
        os.rmdir(self.path("d"))
        os.symlink("elsewhere", self.path("d"))
        code, out = self.script("restore", self.base, backup)
        self.assertEqual(code, 1, out)
        self.assertIn("Verknüpfung", out)
        self.assertEqual(self.read("elsewhere/f"), "keep\n")

    def test_no_restore_through_a_new_link_further_up(self):
        self.write("x/b/c/f", "saved\n")
        os.makedirs(self.path("elsewhere"))
        backup = self.backup("rm -r x/b/c", "f " + self.path("x/b/c"))
        shutil.rmtree(self.path("x"))
        os.symlink("elsewhere", self.path("x"))
        code, out = self.script("restore", self.base, backup)
        self.assertEqual(code, 1, out)
        self.assertEqual(os.listdir(self.path("elsewhere")), [])

    def test_a_name_that_looks_like_a_pattern(self):
        self.write("a[1]", "one\n")
        self.write("a1", "two\n")
        backup = self.backup("rm 'a[1]'", "f " + self.path("a[1]"))
        shown = self.script("show", self.base, backup)[1]
        self.assertIn(self.path("a[1]"), shown)

    def test_a_name_with_a_slash_follows_the_link(self):
        self.write("real/f", "one\n")
        os.symlink("real", self.path("alias"))
        backup = self.backup("rm -r alias/", "f " + self.path("alias") + "/")
        self.assertIn(self.path("real/f"), self.script("show", self.base, backup)[1])

    def test_restore_although_the_current_state_is_large(self):
        self.write("f", "small\n")
        backup = self.backup("cp big f", "f " + self.path("f"))
        with open(self.path("f"), "wb") as f:
            f.write(b"x" * (51 * 1024 * 1024))
        code, out = self.script("restore", self.base, backup)
        self.assertEqual(code, 0, out)
        self.assertEqual(self.read("f"), "small\n")

    def test_an_empty_folder_comes_back(self):
        os.makedirs(self.path("empty"))
        backup = self.backup("rmdir empty", "f " + self.path("empty"))
        os.rmdir(self.path("empty"))
        self.assertEqual(self.script("restore", self.base, backup)[0], 0)
        self.assertTrue(os.path.isdir(self.path("empty")))

    def test_owner_and_mode_only(self):
        self.write("d/a", "a\n", 0o600)
        os.chmod(self.path("d"), 0o700)
        backup = self.backup("chmod -R 777 d", "r " + self.path("d"))
        os.chmod(self.path("d/a"), 0o777)
        os.chmod(self.path("d"), 0o777)
        self.assertFalse(os.path.exists(os.path.join(self.base, backup, "files.tar")))
        self.assertEqual(self.script("restore", self.base, backup)[0], 0)
        self.assertEqual(stat.S_IMODE(os.stat(self.path("d/a")).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(self.path("d")).st_mode), 0o700)

    def test_a_source_pattern_that_matches_nothing_saves_nothing_of_the_destination(self):
        # cp -r new/. d with only a hidden file in new: new/* matches nothing, and d/* is not what cp overwrites
        self.write("new/.nomedia", "new\n")
        self.write("d/.nomedia", "old\n")
        self.write("d/photo", "stays\n")
        folder, source = self.path("d"), self.path("new")
        backup = self.backup("cp -r new/. d", "n " + folder, "C " + folder + "\t" + source + "/*",
                             "C " + folder + "\t" + source + "/.*")
        shown = self.script("show", self.base, backup)[1].splitlines()
        self.assertIn(self.path("d/.nomedia"), shown)
        self.assertNotIn(self.path("d/photo"), shown)

    def test_a_link_to_a_folder_as_destination_is_not_saved_itself(self):
        # cp a /sdcard: the link /sdcard stays as it is, the command writes into the folder it points to
        os.makedirs(self.path("real"))
        os.symlink("real", self.path("link"))
        code, out = self.save("cp a link", "N " + self.path("link"))
        self.assertEqual((code, out), (0, "rootbackup -\n"))

    def test_ln_n_saves_a_link_to_a_folder_as_the_link_it_replaces(self):
        os.makedirs(self.path("real"))
        os.symlink("real", self.path("link"))
        backup = self.backup("ln -sfn x link", "l " + self.path("link"))
        os.remove(self.path("link"))
        os.symlink("other", self.path("link"))
        self.assertEqual(self.script("restore", self.base, backup)[0], 0)
        self.assertEqual(os.readlink(self.path("link")), "real")
        # nothing that is no link: a real folder is not saved
        self.assertEqual(self.save("ln -sfn x real", "l " + self.path("real")), (0, "rootbackup -\n"))

    def test_a_restore_of_the_mode_does_not_call_chown_when_the_owner_is_the_same(self):
        # chown clears the file capabilities of a binary: it is called only where owner or group differ
        self.write("d/a", "a\n", 0o600)
        stub = self.path("stub")
        os.makedirs(stub)
        with open(os.path.join(stub, "chown"), "w", encoding="utf-8") as f:
            f.write('#!/bin/sh\necho "$@" >> "%s"\n' % self.path("chown.log"))
        os.chmod(os.path.join(stub, "chown"), 0o755)
        env = dict(os.environ, PATH=stub + os.pathsep + os.environ["PATH"])
        backup = self.backup("chmod 777 d/a", "m " + self.path("d/a"))
        os.chmod(self.path("d/a"), 0o777)
        self.assertEqual(self.script("restore", self.base, backup, env=env)[0], 0)
        self.assertEqual(stat.S_IMODE(os.stat(self.path("d/a")).st_mode), 0o600)
        self.assertFalse(os.path.exists(self.path("chown.log")))

    def test_copy_into_a_folder(self):
        for name in ("d/a", "d/.hidden", "d/big", "new/a", "new/.hidden"):
            self.write(name, "old\n")
        folder = "c " + self.path("d") + "\t"
        # a name, a pattern of names, and everything that a folder contains
        for sources, saved, left in (([folder + "/a"], ["d/a"], ["d/big", "d/.hidden"]),
                                     ([folder + self.path("new/*")], ["d/a"], ["d/big", "d/.hidden"]),
                                     ([folder + self.path("new/*"), folder + self.path("new/.*")],
                                      ["d/a", "d/.hidden"], ["d/big"])):
            backup = self.backup("cp ... d", "n " + self.path("d"), *sources)
            shown = self.script("show", self.base, backup)[1].splitlines()
            for name in saved:
                self.assertIn(self.path(name), shown)
            for name in left + ["d"]:
                self.assertNotIn(self.path(name), shown)

    def test_copy_into_folders_that_a_pattern_names(self):
        self.write("to1/a", "old\n")
        self.write("new/a", "new\n")
        backup = self.backup("cp new/a to*", "n " + self.path("to*"), "c " + self.path("to*") + "\t/a")
        self.assertIn(self.path("to1/a"), self.script("show", self.base, backup)[1])

    def move_onto_a_link(self, env=None):
        """What is saved of mv new link, the link pointing to "target"."""
        self.write("new", "n\n")
        self.write("target", "kept\n")
        os.symlink("target", self.path("link"))
        new, link = self.path("new"), self.path("link")
        code, out = self.script("save", self.base, "f " + new, "v " + link + "\t" + new, "n " + link, "", "mv", env=env)
        self.assertEqual(code, 0, out)
        return self.script("show", self.base, out.split()[1])[1].splitlines()

    def test_move_onto_a_link_leaves_its_target(self):
        shown = self.move_onto_a_link()
        self.assertIn(self.path("link"), shown)
        self.assertNotIn(self.path("target"), shown)

    def other_filesystems(self):
        """The environment in which stat names another device for every file."""
        real = shutil.which("stat")
        self.write("fake/stat", '#!/bin/sh\n[ "$2" != %d ] || { echo "$3"; exit 0; }\nexec ' + real + ' "$@"\n', 0o755)
        return dict(os.environ, PATH=self.path("fake") + os.pathsep + os.environ["PATH"])

    def test_move_from_another_filesystem_writes_through_a_link(self):
        self.assertIn(self.path("target"), self.move_onto_a_link(self.other_filesystems()))

    def test_move_onto_a_link_that_the_command_makes(self):
        # new link -> second -> target: only a move that has to copy writes through both
        self.write("new", "n\n")
        self.write("target", "kept\n")
        os.symlink("target", self.path("second"))
        others = self.other_filesystems()
        for before, new, may_write in (("", "new", True), ("cp /x %s && " % self.path("made/file"), "made/file", True),
                                       ("test -e x && ", "missing", False)):
            lines = plan(before + "ln -sT %s %s && mv %s %s" % tuple(map(self.path, ("second", "link", new, "link"))))[1:]
            for env, saved in ((None, False), (others, may_write)):
                code, out = self.script("save", self.base, *lines, "f " + self.path("new"), "", "mv", env=env)
                self.assertEqual(code, 0, out)
                shown = self.script("show", self.base, out.split()[1])[1].splitlines()
                self.assertEqual((self.path("second") in shown, self.path("target") in shown), (saved, saved), new)

    def test_move_into_a_folder_behind_a_link_that_the_command_makes(self):
        # the entry there is replaced by a move on the same filesystem, a link as the link
        self.write("a", "n\n")
        self.write("target", "kept\n")
        os.mkdir(self.path("dir"))
        os.symlink("../target", self.path("dir/a"))
        lines = plan("ln -sfn %s %s && mv %s %s" % (self.path("dir"), self.path("alias"), self.path("a"), self.path("alias")))[1:]
        for env, saved in ((None, False), (self.other_filesystems(), True)):
            code, out = self.script("save", self.base, *lines, "", "mv", env=env)
            self.assertEqual(code, 0, out)
            shown = self.script("show", self.base, out.split()[1])[1].splitlines()
            self.assertEqual((self.path("dir/a") in shown, self.path("target") in shown), (True, saved))

    def test_a_move_without_a_source_saves_nothing_behind_a_link(self):
        self.write("target", "kept\n")
        os.symlink("target", self.path("link"))
        env = self.other_filesystems()
        for before, saved in (("", False), ("echo x > %s && " % self.path("missing"), True)):
            lines = plan(before + "mv %s %s" % (self.path("missing"), self.path("link")))[1:]
            code, out = self.script("save", self.base, *lines, "", "mv", env=env)
            self.assertEqual(code, 0, out)
            shown = self.script("show", self.base, out.split()[1])[1].splitlines()
            self.assertEqual(self.path("target") in shown, saved)

    def test_a_file_that_two_lines_name_counts_once(self):
        with open(self.path("big"), "wb") as f:
            f.write(b"x" * (30 * 1024 * 1024))
        os.symlink("big", self.path("link"))
        big = self.path("big")
        shown = self.script("show", self.base, self.backup("x", "f " + big, "F " + self.path("link"), "N " + big))[1].splitlines()
        self.assertEqual(shown.count(big), 1)
        self.assertIn(self.path("link"), shown)

    def test_copy_of_a_folder_saves_what_it_overwrites(self):
        self.write("new/sub/f", "new\n")
        self.write("d/new/other", "stays\n")
        self.write("target", "kept\n")
        os.makedirs(self.path("d/new/sub"))
        os.symlink("../../../target", self.path("d/new/sub/f"))
        folder, source = self.path("d"), self.path("new")
        backup = self.backup("cp -r new d", "n " + folder, "C " + folder + "\t" + source)
        shown = self.script("show", self.base, backup)[1].splitlines()
        self.assertIn(self.path("target"), shown)
        self.assertNotIn(self.path("d/new/other"), shown)
        self.write("target", "overwritten\n")
        self.assertEqual(self.script("restore", self.base, backup)[0], 0)
        self.assertEqual(self.read("target"), "kept\n")

    def test_copy_onto_a_folder_with_t_saves_only_what_it_overwrites(self):
        self.write("new/f", "new\n")
        self.write("d/f", "old\n")
        self.write("d/other", "stays\n")
        folder, source = self.path("d"), self.path("new")
        backup = self.backup("cp -rT new d", "N " + folder, "C " + folder + "\t" + source + "/*",
                             "C " + folder + "\t" + source + "/.*")
        shown = self.script("show", self.base, backup)[1].splitlines()
        self.assertIn(self.path("d/f"), shown)
        self.assertNotIn(self.path("d/other"), shown)
        self.assertNotIn(folder, shown)

    def test_a_file_that_is_gone_is_an_error_of_the_restore(self):
        self.write("f", "f\n")
        backup = self.backup("chmod 600 f", "m " + self.path("f"))
        os.remove(self.path("f"))
        code, out = self.script("restore", self.base, backup)
        self.assertEqual(code, 1, out)
        self.assertIn(self.path("f"), out)

    def test_holes_count_for_the_limit(self):
        self.write("sparse", "")
        os.truncate(self.path("sparse"), 60 * 1024 * 1024)
        code, out = self.script("save", self.base, "f " + self.path("sparse"), "", "rm sparse")
        self.assertEqual(code, 1, out)
        self.assertIn("Mehr als 50 MB", out)
        self.assertEqual(os.listdir(self.base), [])

    def test_a_large_file_behind_a_new_link_does_not_stop_the_command(self):
        self.write("old", "old\n")
        self.write("new", "new\n")
        os.mkdir(self.path("d"))
        for name in ("big", "d/big"):
            self.write(name, "")
            os.truncate(self.path(name), 60 * 1024 * 1024)
        os.symlink(self.path("big"), self.path("link"))
        big, old, new = self.path("big"), "f " + self.path("old"), "?\tF " + self.path("new")
        for large, said in (("F " + big, big), ("F " + self.path("link"), self.path("link")), ("f " + self.path("d"), self.path("d")),
                            ("f " + self.path("b[i]g*"), self.path("b[i]g*")), ("C " + self.path("d") + "\t" + big, self.path("d")),
                            ("+e " + big + "\tF " + big, big)):
            code, out = self.save("x", "?\t" + large, old, new)
            self.assertEqual((code, out.splitlines()[:-1]), (0, ["notsaved " + said]))
            shown = self.script("show", self.base, out.split()[-1])[1].splitlines()
            self.assertIn(self.path("old"), shown)
            self.assertIn(self.path("new"), shown)
            self.assertNotIn(big, shown)
        self.assertEqual(self.save("x", "?\tF " + big), (0, "notsaved %s\nrootbackup -\n" % big))
        for lines in (("?\tF " + big, "F " + big), ("F " + big, new)):   # the command names it itself: that one does stop it
            code, out = self.save("x", *lines)
            self.assertEqual(code, 1, out)
            self.assertIn("Mehr als 50 MB", out)

    def test_what_the_command_names_itself_comes_first(self):
        for name in ("a", "b"):
            with open(self.path(name), "wb") as f:
                f.write(b"x" * (30 * 1024 * 1024))
        code, out = self.save("x", "?\tF " + self.path("a"), "f " + self.path("b"))
        self.assertEqual((code, out.splitlines()[0]), (0, "notsaved " + self.path("a")))
        shown = self.script("show", self.base, out.split()[-1])[1].splitlines()
        self.assertIn(self.path("b"), shown)
        self.assertNotIn(self.path("a"), shown)

    def test_a_file_behind_a_new_link_comes_back(self):
        self.write("old", "old\n", 0o640)
        self.write("new", "new\n", 0o600)
        backup = self.backup("x", "?\tF " + self.path("new"), "f " + self.path("old"), "?\tm " + self.path("old"))
        self.write("old", "x\n")
        self.write("new", "x\n", 0o644)
        self.assertEqual(self.script("restore", self.base, backup)[0], 0)
        self.assertEqual((self.read("old"), self.read("new")), ("old\n", "new\n"))
        self.assertEqual(stat.S_IMODE(os.stat(self.path("new")).st_mode), 0o600)

    def test_a_condition_decides_when_the_backup_is_made(self):
        self.write("big", "")
        os.truncate(self.path("big"), 60 * 1024 * 1024)
        self.write("old", "old\n")
        os.mkdir(self.path("dir"))
        os.symlink(self.path("dir"), self.path("link"))
        os.symlink(self.path("nowhere"), self.path("loose"))
        for condition, name in (("-d", "dir"), ("-d", "link"), ("+D", "link"), ("+d", "old"), ("+d", "none"), ("+e", "none"),
                                ("-e", "old"), ("-e", "link"), ("-e", "loose")):
            backup = self.backup("x", "%s %s\tf %s" % (condition, self.path(name), self.path("big")), "f " + self.path("old"))
            shown = self.script("show", self.base, backup)[1].splitlines()
            self.assertIn(self.path("old"), shown)
            self.assertNotIn(self.path("big"), shown, "%s %s" % (condition, name))
        for condition, name in (("+d", "dir"), ("+d", "link"), ("+D", "dir"), ("-D", "link"), ("-d", "none"), ("-d", "old"), ("-e", "none"), ("+e", "loose")):
            line = "+d %s\t+e %s\t%s %s\tf %s" % (self.path("dir"), self.path("link"), condition, self.path(name), self.path("old"))
            shown = self.script("show", self.base, self.backup("x", line))[1].splitlines()
            self.assertIn(self.path("old"), shown, "%s %s" % (condition, name))

    def test_a_name_with_brackets_takes_no_other_file(self):
        self.write("report[1].pdf", "new\n")
        self.write("d/report[1].pdf", "old\n")
        self.write("d/report1.pdf", "other\n")
        folder = self.path("d")
        backup = self.backup("cp", "n " + folder, "c " + folder + "\t" + self.path("report[[]1].pdf"))
        shown = self.script("show", self.base, backup)[1].splitlines()
        self.assertIn(self.path("d/report[1].pdf"), shown)
        self.assertNotIn(self.path("d/report1.pdf"), shown)

    def test_show_keeps_the_terminal(self):
        self.write("a\x1b[2Jb", "x\n")
        backup = self.backup("rm a\x1b[2Jb", "f " + self.path("a\x1b*"))
        for mode, lines in (("show", (backup,)), ("list", ())):
            self.assertNotIn("\x1b", self.script(mode, self.base, *lines)[1])

    def test_a_name_with_a_newline_is_no_backup(self):
        # in the lists it would be two names, and a restore would act on the second one
        self.write("d/a\nb", "x\n")
        for line in ("f " + self.path("d"), "r " + self.path("d"), "f " + self.path("d/a*")):
            code, out = self.save("rm -r d", line)
            self.assertEqual(code, 1, line)
            self.assertIn("Zeilenumbruch", out)
        self.assertEqual(os.listdir(self.base), [])

    def test_nothing_there(self):
        self.assertEqual(self.save("touch new", "f " + self.path("new")), (0, "rootbackup -\n"))
        self.assertEqual(os.listdir(self.base), [])

    def test_too_big_or_the_backups_themselves(self):
        with open(self.path("big"), "wb") as f:
            f.write(b"x" * (51 * 1024 * 1024))
        code, out = self.save("rm big", "f " + self.path("big"))
        self.assertEqual(code, 1)
        self.assertIn("Mehr als 50 MB", out)
        for target in (self.path("adb"), self.base):
            code, out = self.save("rm -r", "f " + target)
            self.assertEqual(code, 1, target)
        self.assertEqual(os.listdir(self.base), [])

    def test_what_cannot_be_read_is_no_backup(self):
        # find, not stat: a toybox find runs its own stat
        self.write("fake/find", "#!/bin/sh\nexit 1\n", 0o755)
        self.write("f", "f\n")
        env = dict(os.environ, PATH=self.path("fake") + os.pathsep + os.environ["PATH"])
        code, out = self.script("save", self.base, "m " + self.path("f"), "", "chmod 600 f", env=env)
        self.assertEqual(code, 1, out)
        self.assertNotIn("rootbackup", out)

    def test_a_failed_write_is_no_backup(self):
        self.write("fake/sort", "#!/bin/sh\nexit 1\n", 0o755)
        self.write("f", "f\n")
        env = dict(os.environ, PATH=self.path("fake") + os.pathsep + os.environ["PATH"])
        code, out = self.script("save", self.base, "f " + self.path("f"), "", "rm f", env=env)
        self.assertEqual(code, 1, out)
        self.assertNotIn("rootbackup", out)

    def test_without_selinux_labels(self):
        # as in the CI, where stat fails on %C
        real = shutil.which("stat")
        self.write("fake/stat", '#!/bin/sh\ncase "$*" in *%C*) exit 1 ;; esac\nexec ' + real + ' "$@"\n', 0o755)
        env = dict(os.environ, PATH=self.path("fake") + os.pathsep + os.environ["PATH"])
        self.write("f", "old\n", 0o640)
        code, out = self.script("save", self.base, "f " + self.path("f"), "", "rm f", env=env)
        self.assertEqual(code, 0, out)
        self.write("f", "new\n", 0o600)
        code, out = self.script("restore", self.base, out.split()[1], env=env)
        self.assertEqual(code, 0, out)
        self.assertEqual(self.read("f"), "old\n")
        self.assertEqual(stat.S_IMODE(os.stat(self.path("f")).st_mode), 0o640)

    def test_the_label_of_a_link_is_restored_on_the_link(self):
        # restorecon -R labels links themselves: a restore sets them back, with chcon -h
        self.write("label", "u:object_r:old:s0\n")
        self.write("fake/stat", '#!/bin/sh\nl=$(cat "%s")\nfor a; do set -- "$@" "$(printf %%s "$a" | sed "s|%%C|$l|g")"; shift; done\n'
                   'exec %s "$@"\n' % (self.path("label"), shutil.which("stat")), 0o755)
        self.write("fake/chcon", '#!/bin/sh\necho "$@" >> "%s"\n' % self.path("chcon.log"), 0o755)
        env = dict(os.environ, PATH=self.path("fake") + os.pathsep + os.environ["PATH"])
        os.makedirs(self.path("d"))
        os.symlink("elsewhere", self.path("d/l"))
        backup = self.backup_in("restorecon -R d", env, "r " + self.path("d"))
        self.write("label", "u:object_r:new:s0\n")
        self.assertEqual(self.script("restore", self.base, backup, env=env)[0], 0)
        with open(self.path("chcon.log"), encoding="utf-8") as f:
            self.assertIn("-h u:object_r:old:s0 " + self.path("d/l"), f.read())

    def test_the_owner_of_a_link_is_restored_on_the_link(self):
        # chown -R changes links themselves: a restore sets them back, with chown -h, and only where they differ
        self.write("fake/chown", '#!/bin/sh\necho "$@" >> "%s"\n' % self.path("chown.log"), 0o755)
        env = dict(os.environ, PATH=self.path("fake") + os.pathsep + os.environ["PATH"])
        os.makedirs(self.path("d"))
        os.symlink("elsewhere", self.path("d/l"))
        backup = self.backup_in("chown -R 0:0 d", env, "r " + self.path("d"))
        self.assertEqual(self.script("restore", self.base, backup, env=env)[0], 0)
        self.assertFalse(os.path.exists(self.path("chown.log")))   # the owner is the same: no chown
        meta = os.path.join(self.base, backup, "meta")
        with open(meta, encoding="utf-8") as f:
            lines = f.read().splitlines()
        lines = [(" ".join(w[:1] + ["12345"] + w[2:]) if w[-1].endswith("/d/l") else line)
                 for line, w in ((line, line.split(" ")) for line in lines)]
        with open(meta, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        self.assertEqual(self.script("restore", self.base, backup, env=env)[0], 0)
        with open(self.path("chown.log"), encoding="utf-8") as f:
            self.assertIn("-h 12345:", f.read())

    def test_a_name_of_another_kind_stops_the_restore_before_it_writes(self):
        # b was a file and is a folder now: nothing is restored, not even a, and no saved mode lands on the folder
        self.write("a", "old a\n", 0o600)
        self.write("b", "old b\n", 0o600)
        backup = self.backup("rm a b", "f " + self.path("a"), "f " + self.path("b"))
        os.remove(self.path("b"))
        self.write("b/inner", "x\n")
        os.chmod(self.path("b"), 0o755)
        self.write("a", "newer a\n", 0o644)
        code, out = self.script("restore", self.base, backup)
        self.assertNotEqual(code, 0, out)
        self.assertEqual(self.read("a"), "newer a\n")
        self.assertEqual(stat.S_IMODE(os.stat(self.path("b")).st_mode), 0o755)

    def test_a_mode_of_a_file_does_not_go_onto_a_folder_that_stands_there_now(self):
        # chmod 644 a, later a became a folder: the restore of the mode alone stops, and the folder keeps its search right
        self.write("a", "a\n", 0o600)
        self.write("b", "b\n", 0o600)
        backup = self.backup("chmod 644 a b", "m " + self.path("a"), "m " + self.path("b"))
        self.assertEqual(open(os.path.join(self.base, backup, "types")).read(), "-\n-\n")
        os.remove(self.path("a"))
        os.makedirs(self.path("a/inner"))
        os.chmod(self.path("a"), 0o755)
        os.chmod(self.path("b"), 0o644)
        code, out = self.script("restore", self.base, backup)
        self.assertNotEqual(code, 0, out)
        self.assertIn("andere Art", out)
        self.assertEqual(stat.S_IMODE(os.stat(self.path("a")).st_mode), 0o755)
        self.assertEqual(stat.S_IMODE(os.stat(self.path("b")).st_mode), 0o644)   # nothing at all: not b either
        # the same kind as then: restored
        os.rmdir(self.path("a/inner"))
        os.rmdir(self.path("a"))
        self.write("a", "new\n", 0o644)
        self.assertEqual(self.script("restore", self.base, backup)[0], 0)
        self.assertEqual(stat.S_IMODE(os.stat(self.path("a")).st_mode), 0o600)

    def test_a_link_that_a_command_made_a_file_comes_back(self):
        # sed -i on a link writes a file in its place: the restore brings the link back, and the file in a saved folder too
        self.write("real", "real\n", 0o600)
        os.symlink("real", self.path("link"))
        self.write("d/x", "x\n", 0o600)
        backup = self.backup("sed -i s/a/b/ link; rm -r d", "f " + self.path("link"), "f " + self.path("d"))
        os.remove(self.path("link"))
        self.write("link", "now a file\n", 0o644)
        os.remove(self.path("d/x"))
        os.symlink("real", self.path("d/x"))
        code, out = self.script("restore", self.base, backup)
        self.assertEqual(code, 0, out)
        self.assertEqual(os.readlink(self.path("link")), "real")
        self.assertEqual((self.read("d/x"), os.path.islink(self.path("d/x"))), ("x\n", False))

    def test_the_mode_of_a_link_does_not_go_onto_a_file_that_stands_there_now(self):
        # chmod -R saved a link inside d; a file stands there now and no files.tar brings the link back
        os.makedirs(self.path("d"))
        os.symlink("nowhere", self.path("d/l"))
        backup = self.backup("chmod -R 755 d", "r " + self.path("d"))
        os.remove(self.path("d/l"))
        self.write("d/l", "file\n", 0o600)
        code, out = self.script("restore", self.base, backup)
        self.assertNotEqual(code, 0, out)
        self.assertEqual(stat.S_IMODE(os.stat(self.path("d/l")).st_mode), 0o600)

    def test_a_backup_without_types_is_restored_as_before(self):
        self.write("a", "a\n", 0o600)
        backup = self.backup("chmod 644 a", "m " + self.path("a"))
        os.remove(os.path.join(self.base, backup, "types"))   # made before there were types
        os.chmod(self.path("a"), 0o644)
        self.assertEqual(self.script("restore", self.base, backup)[0], 0)
        self.assertEqual(stat.S_IMODE(os.stat(self.path("a")).st_mode), 0o600)

    def test_a_failed_extraction_names_the_backup_of_the_state_before(self):
        # the extraction may have written some files: the message says which backup brings them back
        self.write("fake/tar", '#!/bin/sh\ncase "$*" in *-xpf*) exit 1 ;; esac\nexec %s "$@"\n' % shutil.which("tar"), 0o755)
        env = dict(os.environ, PATH=self.path("fake") + os.pathsep + os.environ["PATH"])
        self.write("f", "old\n", 0o600)
        backup = self.backup("rm f", "f " + self.path("f"))
        self.write("f", "newer\n", 0o600)
        code, out = self.script("restore", self.base, backup, env=env)
        self.assertNotEqual(code, 0, out)
        before = [name for name in os.listdir(self.base) if not name.startswith(".") and name != backup]
        self.assertEqual(len(before), 1, out)
        self.assertIn("rootbridge root-restore " + before[0], out)
        self.assertEqual(self.read("f"), "newer\n")

    def test_a_stat_that_says_words_instead_of_a_label_gives_no_label(self):
        # GNU stat without SELinux can print words for %C: they would shift the names of the meta lines
        real = shutil.which("stat")
        self.write("fake/stat", '#!/bin/sh\nfor a; do set -- "$@" "$(printf %s "$a" | sed "s|%C|not enabled here|g")"; shift; done\n'
                   'exec ' + real + ' "$@"\n', 0o755)
        env = dict(os.environ, PATH=self.path("fake") + os.pathsep + os.environ["PATH"])
        self.write("d/f", "old\n", 0o640)
        backup = self.backup_in("rm d/f", env, "f " + self.path("d/f"))
        self.write("d/f", "new\n", 0o600)
        self.assertEqual(self.script("restore", self.base, backup, env=env)[0], 0)
        self.assertEqual(self.read("d/f"), "old\n")
        shown = self.script("show", self.base, backup, env=env)[1].splitlines()
        self.assertIn(self.path("d/f"), shown)

    def test_an_interrupted_save_is_not_listed(self):
        self.write("fake/mv", "#!/bin/sh\nkill -9 $PPID\n", 0o755)
        self.write("f", "f\n")
        env = dict(os.environ, PATH=self.path("fake") + os.pathsep + os.environ["PATH"])
        code, out = self.script("save", self.base, "f " + self.path("f"), "", "rm f", env=env)
        self.assertNotEqual(code, 0)
        self.assertNotIn("rootbackup", out)
        self.assertEqual(self.script("list", self.base), (0, ""))

    def test_unknown_backup(self):
        os.makedirs(self.base)
        for backup in ("../..", "20260101-000000-1"):
            self.assertEqual(self.script("restore", self.base, backup)[0], 1)


if __name__ == "__main__":
    unittest.main()
