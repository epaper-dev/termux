package dev.epaper.rootbridge.probe;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Intent;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.AudioTrack;
import android.media.MediaRecorder;
import android.os.IBinder;
import android.os.PowerManager;

import java.io.File;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

/** Keeps the guest running in the background, opens windows for Termux and records. */
public final class ProbeService extends Service {
    static final String START = "start", WINDOW = "window", RECORD = "record";
    static final String LOG = "guest.log";
    /** The result of the last recording, for the report. */
    static volatile String recording = "noch nicht probiert";
    private static final int RATE = 16000;
    /** Shorter than window.py waits. */
    private static final int READY_SECONDS = 120;

    private final Object starting = new Object();
    private final List<Process> processes = new ArrayList<>();
    private Thread recorder;
    private boolean stopped;
    private int jobs;
    private volatile int lastStart;
    private volatile Process main;
    private PowerManager.WakeLock wakeLock;

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }

    @Override
    public void onCreate() {
        NotificationManager manager = getSystemService(NotificationManager.class);
        manager.createNotificationChannel(new NotificationChannel("guest", "Gast", NotificationManager.IMPORTANCE_LOW));
        PendingIntent open = PendingIntent.getActivity(this, 0, new Intent(this, MainActivity.class), PendingIntent.FLAG_IMMUTABLE);
        startForeground(1, new Notification.Builder(this, "guest").setSmallIcon(android.R.drawable.ic_menu_manage)
                .setContentTitle("Rootbridge Probe").setContentText("Läuft im Hintergrund").setContentIntent(open).build());
        wakeLock = getSystemService(PowerManager.class).newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "rootbridge:probe");
        wakeLock.acquire();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        lastStart = startId;
        String action = intent == null ? START : intent.getAction();   // null: Android started the service again
        if (WINDOW.equals(action)) {
            work("Fenster öffnet nicht", () -> openWindow(intent));
        } else if (!RECORD.equals(action)) {
            work("Gast startet nicht", this::startGuest);
        } else if (recorder == null || !recorder.isAlive()) {
            recorder = work("Aufnahme", this::record);
        }
        return START_STICKY;
    }

    /** Runs the job beside the others. After the last one the service ends, and with it the wake lock. */
    private Thread work(String name, Job job) {
        synchronized (processes) {
            jobs++;
        }
        Thread thread = new Thread(() -> {
            try {
                job.run();
            } catch (IOException | InterruptedException e) {
                log(name + ": " + e.getMessage());
            } finally {
                synchronized (processes) {
                    jobs--;
                    if (jobs == 0) stopSelf(lastStart);   // not when a newer start is on its way
                }
            }
        });
        thread.start();
        return thread;
    }

    @Override
    public void onDestroy() {
        synchronized (processes) {
            stopped = true;
            for (Process process : processes) process.destroy();
        }
        if (recorder != null) recorder.interrupt();
        wakeLock.release();
    }

    /** A process of the guest that ends with the service; none starts any more once the service has ended. */
    private Process launch(ProcessBuilder command) throws IOException {
        synchronized (processes) {
            if (stopped) throw new IOException("der Gast ist beendet");
            Process process = command.redirectOutput(ProcessBuilder.Redirect.appendTo(new File(getFilesDir(), LOG))).start();
            processes.add(process);
            return process;
        }
    }

    private void startGuest() throws IOException, InterruptedException {
        synchronized (starting) {
            if (main != null && main.isAlive()) return;
            Guest guest = new Guest(this);
            guest.prepare();
            Process process = launch(guest.command("/bin/sh", "/probe/start.sh"));
            main = process;
            work("Gast", () -> log("Der Gast ist beendet, Status " + process.waitFor()));
        }
    }

    /** The guest connects to the port on which window.py waits in Termux; the token goes through stdin, no other app sees it there. */
    private void openWindow(Intent intent) throws IOException, InterruptedException {
        startGuest();
        Guest guest = new Guest(this);
        for (int i = 0; i < READY_SECONDS && !guest.ready() && main.isAlive(); i++) Thread.sleep(1000);   // the first start loads Python
        if (!guest.ready()) throw new IOException("Python ließ sich nicht in den Gast laden");
        Process window = launch(guest.command("/usr/bin/python3", "/probe/connect.py",
                String.valueOf(intent.getIntExtra("port", 0)), String.valueOf(intent.getIntExtra("rows", 24)),
                String.valueOf(intent.getIntExtra("cols", 80))));
        window.getOutputStream().write((intent.getStringExtra("token") + "\n").getBytes("UTF-8"));
        window.getOutputStream().close();
        window.waitFor();
    }

    /** In 10 seconds, so that Termux can be in front by then: three seconds from the microphone, then back through the speaker. */
    private void record() {
        try {
            recording = "läuft";
            Thread.sleep(10000);
            short[] sound = new short[RATE * 3];
            AudioRecord microphone = new AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, RATE, AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT, sound.length * 2);
            int count = 0;
            try {
                microphone.startRecording();
                while (count < sound.length && !Thread.interrupted()) {
                    int n = microphone.read(sound, count, Math.min(RATE / 10, sound.length - count));
                    if (n <= 0) break;
                    count += n;
                }
            } finally {
                microphone.release();
            }
            if (count < sound.length) throw new InterruptedException("nach " + count + " Werten abgebrochen");
            int peak = 0;
            for (int i = 0; i < count; i++) peak = Math.max(peak, Math.abs((int) sound[i]));
            recording = count + " Werte, lautester " + peak + " von 32768"
                    + (MainActivity.visible ? ", die App war im Vordergrund" : ", die App war im Hintergrund") + (peak == 0 ? ": STUMM" : "");
            play(sound, count);
        } catch (InterruptedException | RuntimeException e) {
            recording = "gescheitert: " + e;
        }
    }

    private static void play(short[] sound, int count) throws InterruptedException {
        AudioTrack track = new AudioTrack.Builder()
                .setAudioAttributes(new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build())
                .setAudioFormat(new AudioFormat.Builder().setSampleRate(RATE).setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                        .setChannelMask(AudioFormat.CHANNEL_OUT_MONO).build())
                .setTransferMode(AudioTrack.MODE_STATIC).setBufferSizeInBytes(count * 2).build();
        track.write(sound, 0, count);
        track.play();
        Thread.sleep(count * 1000L / RATE + 500);
        track.release();
    }

    private void log(String line) {
        try (java.io.FileWriter out = new java.io.FileWriter(new File(getFilesDir(), LOG), true)) {
            out.write(line + "\n");
        } catch (IOException ignored) {
            // the report shows that the guest does not run
        }
    }

    private interface Job {
        void run() throws IOException, InterruptedException;
    }
}
