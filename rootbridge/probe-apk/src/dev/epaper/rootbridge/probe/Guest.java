package dev.epaper.rootbridge.probe;

import android.content.Context;
import android.os.Environment;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;
import java.util.concurrent.TimeUnit;

/** The small guest (Alpine) below the files of the app, started with proot under the user number of the app. */
final class Guest {
    static final String HOOK = "/etc/probe/hook";
    private static final String[] SCRIPTS = {"start.sh", "connect.py"};

    private final Context context;
    final File root;
    /** Belongs to Android, the app can only read and run what is in it. */
    final File libs;

    Guest(Context context) {
        this.context = context;
        root = new File(context.getFilesDir(), "guest");
        libs = new File(context.getApplicationInfo().nativeLibraryDir);
    }

    /** Unpacks the guest once; the scripts of the probe come fresh from the APK at every start. */
    void prepare() throws IOException, InterruptedException {
        synchronized (Guest.class) {
            unpack();
        }
    }

    /** start.sh has put Python into the guest, so a window can open. */
    boolean ready() {
        return new File(root, "root/ready").exists();
    }

    private void unpack() throws IOException, InterruptedException {
        if (!root.isDirectory()) {
            File archive = new File(context.getCacheDir(), "guest.tgz");
            copyAsset("guest.bin", archive);
            File part = new File(context.getFilesDir(), "guest.part");
            run(60, "/system/bin/rm", "-rf", part.getPath());
            if (!part.mkdirs()) throw new IOException("Ordner für den Gast ließ sich nicht anlegen");
            Result r = run(120, "/system/bin/tar", "-xzf", archive.getPath(), "-C", part.getPath());
            if (r.status != 0) throw new IOException("Gast ließ sich nicht entpacken: " + r.output);
            if (!part.renameTo(root)) throw new IOException("Gast ließ sich nicht umbenennen");
            archive.delete();
        }
        File probe = new File(root, "probe");
        probe.mkdirs();
        for (String name : SCRIPTS) copyAsset(name, new File(probe, name));
        File hook = new File(root, HOOK);   // a place in the guest for the hook of the APK
        hook.getParentFile().mkdirs();
        write(hook, "placeholder\n");
        write(new File(root, "etc/resolv.conf"), "nameserver 1.1.1.1\nnameserver 8.8.8.8\n");
    }

    /** proot with the command in the guest; the hook of the APK lies over its place in the guest. */
    ProcessBuilder command(String... inGuest) {
        File tmp = new File(context.getCacheDir(), "proot");
        tmp.mkdirs();
        String sdcard = Environment.getExternalStorageDirectory().getPath();
        List<String> args = new ArrayList<>(Arrays.asList(
                lib("libproot.so"), "-0", "--link2symlink", "--kill-on-exit", "-r", root.getPath(),
                "-b", "/dev", "-b", "/proc", "-b", "/sys", "-b", sdcard + ":/sdcard",
                "-b", lib("libhook.so") + ":" + HOOK, "-w", "/root",
                "/usr/bin/env", "-i", "HOME=/root", "TERM=xterm-256color", "LANG=C.UTF-8",
                "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"));
        args.addAll(Arrays.asList(inGuest));
        ProcessBuilder builder = new ProcessBuilder(args).redirectErrorStream(true);
        Map<String, String> env = builder.environment();
        env.put("LD_LIBRARY_PATH", libs.getPath());
        env.put("PROOT_LOADER", lib("libproot-loader.so"));
        env.put("PROOT_TMP_DIR", tmp.getPath());
        return builder;
    }

    Result inGuest(int seconds, String... command) throws IOException, InterruptedException {
        return run(seconds, command(command));
    }

    String lib(String name) {
        return new File(libs, name).getPath();
    }

    static Result run(int seconds, String... command) throws IOException, InterruptedException {
        return run(seconds, new ProcessBuilder(command).redirectErrorStream(true));
    }

    private static Result run(int seconds, ProcessBuilder builder) throws IOException, InterruptedException {
        Process process = builder.start();
        process.getOutputStream().close();
        ByteArrayOutputStream output = new ByteArrayOutputStream();
        Thread reader = new Thread(() -> {
            try {
                copy(process.getInputStream(), output);
            } catch (IOException ignored) {
                // the process was ended
            }
        });
        reader.start();
        boolean ended = process.waitFor(seconds, TimeUnit.SECONDS);
        if (!ended) process.destroy();
        reader.join(2000);
        return new Result(ended ? process.exitValue() : -1, output.toString("UTF-8").trim());
    }

    /** A script straight from the APK: a copy in the guest could be changed by the guest. */
    String asset(String name) throws IOException {
        ByteArrayOutputStream text = new ByteArrayOutputStream();
        try (InputStream in = context.getAssets().open(name)) {
            copy(in, text);
        }
        return text.toString("UTF-8");
    }

    private void copyAsset(String name, File target) throws IOException {
        try (InputStream in = context.getAssets().open(name); OutputStream out = new FileOutputStream(target)) {
            copy(in, out);
        }
    }

    private static void copy(InputStream in, OutputStream out) throws IOException {
        byte[] buffer = new byte[65536];
        for (int n = in.read(buffer); n > 0; n = in.read(buffer)) out.write(buffer, 0, n);
    }

    static void write(File file, String text) throws IOException {
        try (OutputStream out = new FileOutputStream(file)) {
            out.write(text.getBytes("UTF-8"));
        }
    }

    /** status -1: not ended in time. */
    static final class Result {
        final int status;
        final String output;

        Result(int status, String output) {
            this.status = status;
            this.output = output;
        }
    }
}
