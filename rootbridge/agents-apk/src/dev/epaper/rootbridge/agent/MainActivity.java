package dev.epaper.rootbridge.agent;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.net.Uri;
import android.os.Bundle;
import android.os.PowerManager;
import android.provider.Settings;
import android.view.MotionEvent;
import android.widget.Button;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.IOException;

/** Asks before Termux may use the app, and for what the app needs from Android. */
public final class MainActivity extends Activity {
    private static final String PAIR = "dev.epaper.rootbridge.agent.PAIR";

    private TextView state;

    @Override
    protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        LinearLayout list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        list.setPadding(32, 32, 32, 32);
        state = new TextView(this);
        state.setTextSize(18);
        list.addView(state);
        Button permissions = new Button(this);
        permissions.setText("Rechte erlauben");
        permissions.setOnClickListener(view -> askForPermissions());
        list.addView(permissions);
        setContentView(list);
        if (saved == null) askToPair(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        askToPair(intent);
    }

    @Override
    protected void onResume() {
        super.onResume();
        state.setText((Pairing.exists(this) ? "Mit Termux gekoppelt" : "Noch nicht mit Termux gekoppelt")
                + (batteryAllowed() ? "\nLäuft auch im Hintergrund" : "\nAndroid darf die Sitzungen im Hintergrund beenden"));
    }

    /** Any app can send this intent, so only the user pairs. */
    private void askToPair(Intent intent) {
        if (!PAIR.equals(intent.getAction())) return;
        String code;
        try {
            code = Pairing.code(Link.token(intent));
        } catch (IOException e) {
            return;
        }
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("Termux diese App benutzen lassen?")
                .setMessage("Nummer " + code + "\n\nNur erlauben, wenn Termux gerade dieselbe Nummer zeigt. Termux startet dann Sitzungen in dieser App, "
                        + "ohne noch einmal zu fragen. Ein Termux, das vorher gekoppelt war, kann es danach nicht mehr.")
                .setPositiveButton("Erlauben", (view, which) -> pair(intent))
                .setNegativeButton("Nein", null).create();
        dialog.show();
        // no other window may lie over the question or a part of it
        dialog.getButton(AlertDialog.BUTTON_POSITIVE).setOnTouchListener((view, event) ->
                (event.getFlags() & (MotionEvent.FLAG_WINDOW_IS_OBSCURED | MotionEvent.FLAG_WINDOW_IS_PARTIALLY_OBSCURED)) != 0);
    }

    private void pair(Intent intent) {
        new Thread(() -> {
            try (Link link = new Link(intent)) {
                link.end(0, Link.OUTPUT, Pairing.renew(this) + "\n");
            } catch (IOException e) {
                runOnUiThread(() -> state.setText("Termux wartet nicht mehr. Bitte dort noch einmal beginnen."));
            }
        }).start();
        askForPermissions();
    }

    private void askForPermissions() {
        try {
            requestPermissions(getPackageManager().getPackageInfo(getPackageName(), PackageManager.GET_PERMISSIONS).requestedPermissions, 1);
        } catch (PackageManager.NameNotFoundException e) {
            throw new IllegalStateException(e);
        }
    }

    @Override
    public void onRequestPermissionsResult(int code, String[] permissions, int[] results) {
        if (!batteryAllowed()) {
            startActivity(new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.parse("package:" + getPackageName())));
        }
    }

    private boolean batteryAllowed() {
        return getSystemService(PowerManager.class).isIgnoringBatteryOptimizations(getPackageName());
    }
}
