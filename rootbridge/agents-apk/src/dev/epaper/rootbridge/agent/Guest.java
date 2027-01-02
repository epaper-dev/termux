package dev.epaper.rootbridge.agent;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Environment;

import java.io.EOFException;
import java.io.File;
import java.io.IOException;
import java.io.OutputStream;
import java.io.RandomAccessFile;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.LinkOption;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/**
 * The guest of the agent below the files of the app: the system (guest), its home, its work folder and its /tmp. It belongs to the user
 * number of the app, so the agent can change it. What it must not change lies in the APK (libs).
 */
final class Guest {
    /** The other end of rootbridge-app-run.py, in the guest (guest/session.py). */
    private static final String SESSION = "/usr/local/lib/termux-rootbridge/session.py";
    private static final String EXCHANGE = "/usr/local/lib/termux-rootbridge/rootbridge_exchange.py";
    /** The index of the hooks, settings and programs in libs (make-guest-files.sh). */
    private static final String INDEX = "librbfiles.so";
    /**
     * Folders of the guest with nothing in them but files of the APK. The folder of the APK lies over each of them, so the agent can put
     * nothing beside those files either (more settings, for example, that switch the hooks off). The two folders above the one of /speak are made
     * by proot for each start; a skill that the agent puts there can do no more than one in its home.
     */
    private static final String[] CLOSED = {"/etc/claude-code", "/etc/claude-code/.claude/skills/speak", "/etc/codex", "/usr/local/lib/termux-rootbridge"};
    /** The exchange folder has the path that it has in Termux; session.py keeps both the same. */
    private static final String BRIDGE = "/data/data/com.termux/files/home/.rootbridge";

    /** What comes from Termux: the system, /root and /root/work. */
    private static final String[] PARTS = {"guest", "home", "work"};

    private final Context context;
    private final File files;
    private final File root;
    /** Belongs to Android, the app can only read and run what is in it. */
    private final File libs;

    Guest(Context context) {
        this.context = context;
        files = context.getFilesDir();
        root = new File(files, "guest");
        libs = new File(context.getApplicationInfo().nativeLibraryDir);
    }

    /** All that a session needs has come from Termux. */
    boolean complete() {
        for (String part : PARTS) {
            if (!new File(files, part).isDirectory()) return false;
        }
        return true;
    }

    /**
     * Takes a part of the guest from Termux, as a tar: the system (its /root is not used), the home or the work folder. A new system takes the
     * place of the old one, but only when it is there whole. A home or a work folder that is there belongs to the agent and stays.
     */
    void unpack(Link link, String name) throws IOException, InterruptedException {
        if (!Arrays.asList(PARTS).contains(name)) throw new IOException("Unbekannter Teil des Gastes: " + name);
        File target = new File(files, name);
        File part = new File(files, name + ".part");
        File old = new File(files, name + ".old");
        if (!target.exists() && old.exists() && !old.renameTo(target)) throw new IOException("Der alte Gast ließ sich nicht zurücklegen");
        if (!target.equals(root) && target.exists()) throw new IOException(name + " ist in der App schon da und bleibt, wie es ist");
        delete(part);
        delete(old);
        if (!part.mkdirs()) throw new IOException("Der Ordner für " + name + " ließ sich nicht anlegen");
        File log = File.createTempFile("tar", ".log", context.getCacheDir());
        try {
            Process tar = new ProcessBuilder("/system/bin/tar", "-xf", "-", "-C", part.getPath())
                    .redirectErrorStream(true).redirectOutput(log).start();
            boolean whole = false;
            try (OutputStream input = tar.getOutputStream()) {
                link.copyInput(input);
                whole = true;
            } catch (EOFException e) {
                throw new IOException("Die Übertragung brach ab");
            } catch (IOException e) {
                if (tar.waitFor() == 0) throw e;   // else tar has ended and says why, below
            } finally {
                if (!whole) tar.destroy();
            }
            if (tar.waitFor() != 0) throw new IOException(name + " ließ sich nicht entpacken: " + tail(log));
            for (String program : new String[]{"usr/bin/env", "usr/bin/python3"}) {
                if (target.equals(root) && !Files.exists(new File(part, program).toPath(), LinkOption.NOFOLLOW_LINKS)) {   // a link leads somewhere only in the guest
                    throw new IOException("Das ist kein Gast, darin fehlt /" + program);
                }
            }
            if (target.exists() && !target.renameTo(old)) throw new IOException("Der alte Gast ließ sich nicht weglegen");
            if (!part.renameTo(target)) throw new IOException(name + " ließ sich nicht an seinen Platz legen");
            delete(old);
        } finally {
            log.delete();
            delete(part);
        }
    }

    /** Everything that came from Termux or was made since: the system, the home with its logins, the work. */
    void remove() throws IOException, InterruptedException {
        for (String part : PARTS) {
            for (String name : new String[]{part, part + ".part", part + ".old"}) delete(new File(files, name));
        }
        for (String name : new String[]{"tmp", "bridge", "proot"}) delete(new File(files, name));
    }

    /** proot with session.py in the guest; it reads on its input where Termux waits. The variants are the ones of the index that belong to this start. */
    ProcessBuilder session(File log, List<String> variants) throws IOException {
        if (!complete()) throw new IOException("In der App ist noch kein vollständiger Gast");
        File home = new File(files, "home"), work = new File(files, "work"), tmp = folder("tmp"), proot = folder("proot");
        new File(home, "work").mkdirs();   // the place for the work folder
        new File(root, BRIDGE).mkdirs();
        List<String> args = new ArrayList<>(Arrays.asList(
                lib("libproot.so"), "-0", "-L", "--link2symlink", "--kill-on-exit", "-r", root.getPath(),
                // /proc before the bindings of /proc/self/fd (termux/bin/rootbridge, agent_run)
                "-b", "/dev", "-b", "/proc", "-b", "/proc/self/fd:/dev/fd", "-b", "/proc/self/fd/0:/dev/stdin",
                "-b", "/proc/self/fd/1:/dev/stdout", "-b", "/proc/self/fd/2:/dev/stderr", "-b", "/sys",
                "-b", home + ":/root", "-b", work + ":/root/work", "-b", tmp + ":/tmp",
                "-b", folder("bridge") + ":" + BRIDGE));
        args.addAll(protectedFiles(variants));
        if (context.checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED) {
            String storage = Environment.getExternalStorageDirectory().getPath();
            args.addAll(Arrays.asList("-b", storage + ":/sdcard", "-b", storage));
            // the folder that the agents share: no app can open its own files to another one, so it lies in the storage
            File share = new File(storage, "rootbridge-share");
            new File(home, "share").mkdirs();
            if (share.isDirectory() || share.mkdirs()) args.addAll(Arrays.asList("-b", share + ":/root/share"));
        }
        args.addAll(Arrays.asList("-w", "/root", "/usr/bin/env", "-i", "LANG=C.UTF-8", "PATH=/usr/bin:/bin", "/usr/bin/python3", "-I", SESSION));
        ProcessBuilder builder = new ProcessBuilder(args).redirectErrorStream(true).redirectOutput(log);
        Map<String, String> env = builder.environment();
        env.put("LD_LIBRARY_PATH", libs.getPath());
        env.put("PROOT_LOADER", lib("libproot-loader.so"));
        env.put("PROOT_TMP_DIR", proot.getPath());
        return builder;
    }

    /** The bindings of what the agent must not change. */
    private List<String> protectedFiles(List<String> variants) throws IOException {
        List<String> args = new ArrayList<>();
        for (String folder : CLOSED) {
            place(folder, true);
            args.addAll(Arrays.asList("-b", libs + ":" + folder));
        }
        args.addAll(Arrays.asList("-b", lib("librbsession.so") + ":" + SESSION, "-b", lib("librbexchange.so") + ":" + EXCHANGE));
        List<String> missing = new ArrayList<>(variants);
        for (String line : Files.readAllLines(new File(libs, INDEX).toPath(), StandardCharsets.UTF_8)) {
            String[] file = line.split(" ");   // name, path, variant
            if (!file[2].equals("-") && !variants.contains(file[2])) continue;
            missing.remove(file[2]);
            if (!closed(file[1])) place(file[1], false);
            args.addAll(Arrays.asList("-b", lib(file[0]) + ":" + file[1]));
        }
        if (!missing.isEmpty()) throw new IOException("Die App kennt nicht: " + missing + ". Eine neue Fassung der App ist nötig");
        return args;
    }

    private static boolean closed(String path) {
        for (String folder : CLOSED) {
            if (path.startsWith(folder + "/")) return true;
        }
        return false;
    }

    /** Makes the place in the guest that a binding lies over. A link on the way would lead it to another place: the agent can make one. */
    private void place(String path, boolean folder) throws IOException {
        String[] names = path.substring(1).split("/");
        File at = root;
        for (int i = 0; i < names.length; i++) {
            at = new File(at, names[i]);
            boolean last = i == names.length - 1;
            if (Files.isSymbolicLink(at.toPath())) {
                if (!last) throw new IOException("Im Gast ist ein Link, wo ein Ordner sein muss: " + path);
                Files.delete(at.toPath());
            }
            if (last && !folder) at.createNewFile();
            else if (!at.isDirectory() && !at.mkdir()) throw new IOException(path + " ließ sich im Gast nicht anlegen");
        }
    }

    private File folder(String name) throws IOException {
        File folder = new File(files, name);
        if (!folder.isDirectory() && !folder.mkdirs()) throw new IOException(name + " ließ sich nicht anlegen");
        return folder;
    }

    private String lib(String name) {
        return new File(libs, name).getPath();
    }

    private static void delete(File folder) throws IOException, InterruptedException {
        if (new ProcessBuilder("/system/bin/rm", "-rf", folder.getPath()).start().waitFor() != 0) {
            throw new IOException(folder.getName() + " ließ sich nicht löschen");
        }
    }

    /** The last 2000 bytes. */
    static String tail(File log) throws IOException {
        try (RandomAccessFile file = new RandomAccessFile(log, "r")) {
            file.seek(Math.max(0, file.length() - 2000));
            byte[] end = new byte[(int) (file.length() - file.getFilePointer())];
            file.readFully(end);
            return new String(end, StandardCharsets.UTF_8).trim();
        }
    }
}
