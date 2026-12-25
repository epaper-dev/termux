package dev.epaper.rootbridge.probe;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.os.Build;
import android.os.Environment;
import android.os.PowerManager;
import android.os.Process;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.Date;
import java.util.List;

/** Answers the questions of the probe (README.md) as text. */
final class Report {
    static final String FILE = "Download/rootbridge-probe.txt";

    private final Context context;
    private final Guest guest;
    private final StringBuilder text = new StringBuilder();

    Report(Context context) {
        this.context = context;
        guest = new Guest(context);
    }

    String make() {
        line("Stand", new Date() + ", Android " + Build.VERSION.RELEASE + ", " + Build.MODEL);
        line("1 Benutzernummer", String.valueOf(Process.myUid()));
        line("2 Akku-Ausnahme", yes(context.getSystemService(PowerManager.class).isIgnoringBatteryOptimizations(context.getPackageName())));
        line("2 Mikrofon erlaubt", yes(allowed(Manifest.permission.RECORD_AUDIO)));
        line("2 Speicher erlaubt", yes(allowed(Manifest.permission.WRITE_EXTERNAL_STORAGE)));
        attempt("3 Gast", () -> inGuest("cat /etc/alpine-release"));
        attempt("3 Speicher im Gast", () -> inGuest("ls /sdcard | wc -l; echo x > /sdcard/Download/.rbx-probe && rm /sdcard/Download/.rbx-probe && echo schreibbar"));
        attempt("3 Netz im Gast", () -> inGuest("wget -q -T 15 -O /dev/null https://dl-cdn.alpinelinux.org/alpine/ && echo ja || echo nein"));
        attempt("3 Python für die Fenster", () -> inGuest("python3 --version"));
        attempt("4 Lebenszeichen", this::heartbeat);
        line("5 Aufnahme", ProbeService.recording);
        attempt("6 Hook, Angriff aus dem Gast", () -> guest.inGuest(40, "/bin/sh", "-c", guest.asset("attack.sh"), "attack.sh",
                Guest.HOOK).output);
        attempt("6 Hook, Angriff ohne proot", () -> Guest.run(20, "/system/bin/sh", "-c", guest.asset("attack.sh"), "attack.sh",
                guest.lib("libhook.so")).output);
        attempt("6 APK beschreibbar", () -> yes(new File(context.getPackageCodePath()).canWrite()));
        attempt("6 Programm im Gast ersetzbar", () -> inGuest(
                "cp /etc/alpine-release /etc/.new && mv -f /etc/.new /etc/alpine-release && echo ja || echo nein"));
        attempt("Letzte Meldungen des Gastes", () -> Guest.run(5, "/system/bin/tail", "-n", "5",
                new File(context.getFilesDir(), ProbeService.LOG).getPath()).output);
        String report = text.toString();
        try {
            Guest.write(new File(Environment.getExternalStorageDirectory(), FILE), report);
        } catch (IOException e) {
            report += "2 Speicher schreiben: gescheitert, " + e.getMessage() + "\n";
        }
        return report;
    }

    private String inGuest(String script) throws IOException, InterruptedException {
        Guest.Result r = guest.inGuest(40, "/bin/sh", "-c", script);
        return r.output + (r.status == 0 ? "" : " (Status " + r.status + ")");
    }

    /** A sign of life every 30 seconds (start.sh): the longest gap tells whether Android stopped the guest while the screen was dark. */
    private String heartbeat() throws IOException {
        File file = new File(guest.root, "root/heartbeat");
        if (!file.exists()) return "keines";
        List<String> lines = Files.readAllLines(file.toPath(), StandardCharsets.UTF_8);
        long first = 0, last = 0, gap = 0, offline = 0;
        for (String entry : lines) {
            String[] parts = entry.split(" ");
            long now = Long.parseLong(parts[0]);
            if (first == 0) first = now;
            else gap = Math.max(gap, now - last);
            last = now;
            if (parts.length > 1 && parts[1].equals("offline")) offline++;
        }
        return lines.size() + " in " + (last - first) / 60 + " Minuten, längste Lücke " + gap + " s, letztes vor "
                + (System.currentTimeMillis() / 1000 - last) + " s, ohne Netz " + offline;
    }

    private boolean allowed(String permission) {
        return context.checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED;
    }

    private static String yes(boolean value) {
        return value ? "ja" : "nein";
    }

    private void line(String name, String value) {
        text.append(name).append(": ").append(value.replace("\n", ", ")).append('\n');
    }

    private void attempt(String name, Check check) {
        try {
            line(name, check.run());
        } catch (Exception e) {
            line(name, "gescheitert, " + e);
        }
    }

    private interface Check {
        String run() throws Exception;
    }
}
