package dev.epaper.rootbridge.agent;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.ComponentName;
import android.content.Intent;
import android.content.ServiceConnection;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.MediaRecorder;
import android.os.Binder;
import android.os.IBinder;
import android.os.PowerManager;
import android.os.SystemClock;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.IOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;

/**
 * Does what Termux asks for, each request on a connection of its own (Link): a session in the guest, a new guest, the state, a recording.
 * It runs while a request runs. It takes no wake lock: whether the phone stays awake is up to Termux.
 */
public final class SessionService extends Service {
    private static final int RATE = 16000;
    private static final int FAILED = 125;

    /**
     * The service is bound to itself while a request runs. Any app can stop an exported service, but Android keeps a bound one, and it stays
     * in the foreground. (A service that is not exported could not be started by Termux, and what the app starts itself may not record.)
     */
    private final ServiceConnection hold = new ServiceConnection() {
        @Override
        public void onServiceConnected(ComponentName name, IBinder binder) {
        }

        @Override
        public void onServiceDisconnected(ComponentName name) {
        }
    };
    private int requests, lastStart;
    /** Sessions that run; -1 while the guest changes. */
    private int sessions;

    @Override
    public IBinder onBind(Intent intent) {
        return new Binder();
    }

    @Override
    public void onCreate() {
        getSystemService(NotificationManager.class).createNotificationChannel(
                new NotificationChannel("session", "Sitzung", NotificationManager.IMPORTANCE_LOW));
    }

    private void showNotification() {
        PendingIntent open = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        startForeground(1, new Notification.Builder(this, "session").setSmallIcon(android.R.drawable.ic_menu_manage)
                .setContentTitle(getApplicationInfo().loadLabel(getPackageManager())).setContentText("Eine Sitzung läuft")
                .setContentIntent(open).build());
    }

    /** Any app can start the service: without the secret of the pairing nothing happens, not even an answer. */
    @Override
    public synchronized int onStartCommand(Intent intent, int flags, int startId) {
        lastStart = startId;
        if (intent == null || !Pairing.fits(this, intent.getStringExtra("secret"))) {
            if (requests == 0) stopSelf(startId);
            return START_NOT_STICKY;
        }
        showNotification();
        if (requests == 0) bindService(new Intent(this, SessionService.class), hold, BIND_AUTO_CREATE);
        requests++;
        new Thread(() -> {
            try {
                answer(intent);
            } catch (IOException | RuntimeException ignored) {
                // nobody listens any more
            } finally {
                requestEnded();
            }
        }).start();
        return START_NOT_STICKY;
    }

    private synchronized void requestEnded() {
        requests--;
        if (requests > 0) return;
        unbindService(hold);
        stopSelf(lastStart);   // not when a newer start is on its way
    }

    private void answer(Intent intent) throws IOException {
        String action = String.valueOf(intent.getStringExtra("action"));
        if (action.equals("run")) {
            String failure = run(intent);
            if (failure != null) try (Link link = new Link(intent)) {
                link.end(FAILED, Link.ERROR, failure + "\n");
            }
            return;
        }
        try (Link link = new Link(intent)) {
            try {
                switch (action) {
                    case "info":
                        link.end(0, Link.OUTPUT, info() + "\n");
                        break;
                    case "unpack":
                        change(link, guest -> guest.unpack(link, String.valueOf(intent.getStringExtra("part"))));
                        break;
                    case "remove":
                        change(link, Guest::remove);
                        break;
                    case "record":
                        record(link, intent.getIntExtra("seconds", 0));
                        break;
                    default:
                        throw new IOException("Die App kennt diesen Auftrag nicht: neue Fassung nötig");
                }
            } catch (IOException | JSONException | InterruptedException | RuntimeException e) {
                link.end(FAILED, Link.ERROR, e.getMessage() + "\n");
            }
        }
    }

    private JSONObject info() throws JSONException {
        PackageInfo app;
        try {
            app = getPackageManager().getPackageInfo(getPackageName(), 0);
        } catch (PackageManager.NameNotFoundException e) {
            throw new IllegalStateException(e);
        }
        synchronized (this) {
            return new JSONObject().put("version", app.versionCode).put("uid", getApplicationInfo().uid)
                    .put("guest", new Guest(this).complete()).put("sessions", Math.max(0, sessions))
                    .put("storage", allowed(Manifest.permission.WRITE_EXTERNAL_STORAGE))
                    .put("microphone", allowed(Manifest.permission.RECORD_AUDIO))
                    .put("battery", getSystemService(PowerManager.class).isIgnoringBatteryOptimizations(getPackageName()));
        }
    }

    private boolean allowed(String permission) {
        return checkSelfPermission(permission) == PackageManager.PERMISSION_GRANTED;
    }

    private interface Change {
        void on(Guest guest) throws IOException, InterruptedException;
    }

    /** No session runs while the guest changes. */
    private void change(Link link, Change change) throws IOException, InterruptedException {
        synchronized (this) {
            if (sessions != 0) throw new IOException("In der App läuft noch eine Sitzung");
            sessions = -1;
        }
        try {
            change.on(new Guest(this));
        } finally {
            synchronized (this) {
                sessions = 0;
            }
        }
        link.end(0, Link.OUTPUT, "");
    }

    /** A session: session.py in the guest connects to Termux itself. Returns why it failed, or null. */
    private String run(Intent intent) {
        synchronized (this) {
            if (sessions < 0) return "Der Gast wird gerade erneuert oder entfernt";
            sessions++;
        }
        File log = null;
        try {
            log = File.createTempFile("session", ".log", getCacheDir());
            String variants = intent.getStringExtra("variants");
            // nothing starts in the guest without managed settings, whatever it is. This guards against a Termux that is too old, not against
            // the agent: it has the number of this app, so it could start proot by itself (README.md)
            if (variants == null || !variants.startsWith("settings")) return "Rootbridge in Termux ist älter als die App: install.sh noch einmal ausführen";
            Process session = new Guest(this).session(log, Arrays.asList(variants.split(","))).start();
            try (OutputStream input = session.getOutputStream()) {   // not as an argument: every program of the guest sees those
                input.write((Link.port(intent) + " " + Link.token(intent) + "\n").getBytes(StandardCharsets.UTF_8));
            }
            return session.waitFor() == 0 ? null : "Die Sitzung ist gescheitert: " + Guest.tail(log);
        } catch (IOException | InterruptedException e) {
            return "Die Sitzung startet nicht: " + e.getMessage();
        } finally {
            if (log != null) log.delete();
            synchronized (this) {
                sessions--;
            }
        }
    }

    /** What the microphone hears: raw sound, 16 bit, mono, 16000 a second. It ends after the seconds, or when Termux hangs up. */
    private void record(Link link, int seconds) throws IOException {
        if (!allowed(Manifest.permission.RECORD_AUDIO)) throw new IOException("Die App darf das Mikrofon nicht benutzen");
        byte[] sound = new byte[RATE / 10 * 2];
        int size = Math.max(sound.length * 4, AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT));
        AudioRecord microphone = new AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO,
                AudioFormat.ENCODING_PCM_16BIT, size);
        try {
            microphone.startRecording();
            for (long end = SystemClock.elapsedRealtime() + seconds * 1000L; SystemClock.elapsedRealtime() < end; ) {
                int count = microphone.read(sound, 0, sound.length);
                if (count <= 0) throw new IOException("Das Mikrofon liefert nichts (" + count + ")");
                link.send(Link.OUTPUT, sound, count);
            }
        } finally {
            microphone.release();
        }
        link.end(0, Link.OUTPUT, "");
    }
}
