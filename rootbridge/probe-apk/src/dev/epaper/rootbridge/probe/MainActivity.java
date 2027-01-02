package dev.epaper.rootbridge.probe;

import android.Manifest;
import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.net.Uri;
import android.os.Bundle;
import android.provider.Settings;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/** The buttons of the probe and the question before Termux gets a window. */
public final class MainActivity extends Activity {
    private static final String OPEN_WINDOW = "dev.epaper.rootbridge.probe.WINDOW";
    static volatile boolean visible;

    private TextView output;

    @Override
    protected void onCreate(Bundle state) {
        super.onCreate(state);
        LinearLayout list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        list.setPadding(32, 32, 32, 32);
        button(list, "1. Rechte erlauben", () -> requestPermissions(new String[]{
                Manifest.permission.WRITE_EXTERNAL_STORAGE, Manifest.permission.READ_EXTERNAL_STORAGE, Manifest.permission.RECORD_AUDIO}, 1));
        button(list, "2. Gast starten", () -> {
            service(new Intent(ProbeService.START));
            show("Der Gast startet. Beim ersten Mal lädt er Python, das dauert etwa eine Minute.");
        });
        button(list, "3. In 10 Sekunden aufnehmen", () -> {
            service(new Intent(ProbeService.RECORD));
            show("Wechsle jetzt zu Termux und sprich nach 10 Sekunden. Danach spielt die App die Aufnahme ab.");
        });
        button(list, "4. Bericht", () -> {
            show("Bericht entsteht …");
            new Thread(() -> {
                String report = new Report(this).make();
                runOnUiThread(() -> show(report));
            }).start();
        });
        button(list, "Beenden", () -> {
            stopService(new Intent(this, ProbeService.class));
            show("Der Gast ist beendet.");
        });
        output = new TextView(this);
        output.setTextIsSelectable(true);
        list.addView(output);
        ScrollView scroll = new ScrollView(this);
        scroll.addView(list);
        setContentView(scroll);
        if (state == null) askForWindow(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        askForWindow(intent);
    }

    @Override
    protected void onStart() {
        super.onStart();
        visible = true;
    }

    @Override
    protected void onStop() {
        visible = false;
        super.onStop();
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        startActivity(new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:" + getPackageName())));
    }

    /** Any app can send this intent, so only the user opens a window. */
    private void askForWindow(Intent intent) {
        if (!OPEN_WINDOW.equals(intent.getAction())) return;
        new AlertDialog.Builder(this).setTitle("Fenster für Termux öffnen?")
                .setMessage("Nur erlauben, wenn du es gerade in Termux gestartet hast. Wer das Fenster bekommt, bedient den Gast dieser App.")
                .setPositiveButton("Öffnen", (dialog, which) -> {
                    service(new Intent(ProbeService.WINDOW).putExtras(intent));
                    moveTaskToBack(true);
                })
                .setNegativeButton("Nein", null).show();
    }

    private void service(Intent intent) {
        startForegroundService(intent.setClass(this, ProbeService.class));
    }

    private void button(LinearLayout list, String label, Runnable action) {
        Button button = new Button(this);
        button.setText(label);
        button.setOnClickListener(view -> action.run());
        list.addView(button);
    }

    private void show(String text) {
        output.setText(text);
    }
}
