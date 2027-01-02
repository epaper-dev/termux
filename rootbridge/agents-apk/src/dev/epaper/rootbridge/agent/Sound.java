package dev.epaper.rootbridge.agent;

import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioManager;
import android.media.AudioRecord;
import android.media.AudioTrack;
import android.media.MediaRecorder;
import android.net.LocalServerSocket;
import android.net.LocalSocket;
import android.os.Process;
import android.os.SystemClock;
import android.system.ErrnoException;
import android.system.Os;
import android.system.OsConstants;

import java.io.Closeable;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.time.LocalTime;
import java.time.temporal.ChronoUnit;
import java.util.HashSet;
import java.util.Set;

/**
 * The loudspeaker and the microphone for the agent, on a socket whose name Termux chose. The app says its proof first, then a connection says "play <rate>" or "record <rate>" in
 * a line, then raw sound goes to the app or comes from it (16 bit, little-endian, mono) until one side hangs up. Only the number of this app is
 * let in: the agent has it, with root as well as without.
 */
final class Sound implements Closeable {
    private static final int GAIN = 2;    // the source for speech recognition is quiet (termux/pulse/default.pa does the same)
    private static final int MAX_LINE = 32;
    private static final int RETRY_MS = 2000, RETRY_EVERY_MS = 200;

    private static volatile String trouble;

    private final LocalServerSocket server;
    private final String proof;
    private final boolean microphone;
    private final Set<LocalSocket> clients = new HashSet<>();
    private boolean closed;

    /** Others may see the name of a socket, and take it while the app does not run: so the session waits for the second half of the token (rbsound.py). */
    Sound(String token, boolean microphone) throws IOException {
        server = new LocalServerSocket("rootbridge.sound." + token.substring(0, 32));
        proof = token.substring(32);
        this.microphone = microphone;
        new Thread(this::listen).start();
    }

    private void listen() {
        while (true) {
            LocalSocket client;
            try {
                client = server.accept();
            } catch (IOException e) {   // closed
                return;
            }
            synchronized (clients) {
                clients.add(client);
                if (closed) hangUp(client);
            }
            new Thread(() -> {
                try (LocalSocket socket = client) {
                    if (socket.getPeerCredentials().getUid() == Process.myUid()) answer(socket);
                } catch (IOException | RuntimeException ignored) {
                    // the agent has hung up, or Android gives no sound: the connection ends
                } finally {
                    synchronized (clients) {
                        clients.remove(client);
                        clients.notifyAll();
                    }
                }
            }).start();
        }
    }

    private static void hangUp(LocalSocket client) {
        try {
            client.shutdownInput();
            client.shutdownOutput();
        } catch (IOException ignored) {
            // the agent was faster
        }
    }

    private void answer(LocalSocket socket) throws IOException {
        socket.getOutputStream().write(proof.getBytes(StandardCharsets.US_ASCII));
        String[] request = line(socket.getInputStream()).split(" ");
        int rate = Integer.parseInt(request[1]);
        if (request[0].equals("play")) play(socket.getInputStream(), rate);
        if (request[0].equals("record") && microphone) record(socket.getOutputStream(), rate);
    }

    private static String line(InputStream in) throws IOException {
        StringBuilder line = new StringBuilder();
        for (int c = in.read(); c != '\n'; c = in.read()) {
            if (c < 0 || line.length() == MAX_LINE) throw new IOException("Kein Auftrag");
            line.append((char) c);
        }
        return line.toString();
    }

    private static void play(InputStream in, int rate) throws IOException {
        int size = Math.max(rate / 10 * 2, AudioTrack.getMinBufferSize(rate, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT));
        AudioTrack speaker = new AudioTrack(
                new AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_SPEECH).build(),
                new AudioFormat.Builder().setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_OUT_MONO).setEncoding(AudioFormat.ENCODING_PCM_16BIT).build(),
                size, AudioTrack.MODE_STREAM, AudioManager.AUDIO_SESSION_ID_GENERATE);
        try {
            byte[] silence = new byte[size], sound = new byte[size];
            speaker.play();
            write(speaker, silence, size);    // Android starts with a full buffer: a short tone would wait for more
            int left = 0;                     // half a value of the last round
            for (int count = in.read(sound); count >= 0; count = in.read(sound, left, size - left)) {
                int ready = left + count;
                left = ready % 2;
                write(speaker, sound, ready - left);
                if (left == 1) sound[0] = sound[ready - 1];
            }
            write(speaker, silence, size);    // until this fits in, the sound before it has been played
        } finally {
            speaker.release();
        }
    }

    private static void write(AudioTrack speaker, byte[] sound, int length) throws IOException {
        if (speaker.write(sound, 0, length) != length) throw new IOException("Android nimmt keinen Ton an");
    }

    /**
     * Records until the agent hangs up. Android may refuse the microphone for a moment: up to version 9 while any other recording runs, also
     * the one before of this app. So this tries again until there was no sound for RETRY_MS.
     */
    private static void record(OutputStream out, int rate) throws IOException {
        short[] heard = new short[rate / 10];
        byte[] sound = new byte[heard.length * 2];
        int size = Math.max(sound.length * 4, AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT));
        AudioRecord source = null;
        String failure = null;
        long lastSound = SystemClock.elapsedRealtime();
        try {
            while (true) {
                if (source == null) source = new AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, rate, AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT, size);
                int count;
                try {
                    count = read(source, heard);
                } catch (IOException e) {
                    source.release();
                    source = null;
                    failure = LocalTime.now().truncatedTo(ChronoUnit.SECONDS) + " " + e.getMessage();
                    trouble = failure;
                    if (SystemClock.elapsedRealtime() - lastSound > RETRY_MS) throw e;
                    SystemClock.sleep(RETRY_EVERY_MS);
                    continue;
                }
                long now = SystemClock.elapsedRealtime();
                if (failure != null) trouble = failure + ", nach " + (now - lastSound) + " ms ging es weiter";
                failure = null;
                lastSound = now;
                for (int i = 0; i < count; i++) {
                    int value = Math.max(Short.MIN_VALUE, Math.min(Short.MAX_VALUE, heard[i] * GAIN));
                    sound[2 * i] = (byte) value;
                    sound[2 * i + 1] = (byte) (value >> 8);
                }
                out.write(sound, 0, count * 2);
            }
        } finally {
            if (source != null) source.release();
        }
    }

    /** The next values of the microphone, whose recording starts with the first call. */
    private static int read(AudioRecord source, short[] heard) throws IOException {
        if (source.getState() != AudioRecord.STATE_INITIALIZED) throw new IOException("Android gibt das Mikrofon nicht frei");
        if (source.getRecordingState() != AudioRecord.RECORDSTATE_RECORDING) source.startRecording();
        if (source.getRecordingState() != AudioRecord.RECORDSTATE_RECORDING) throw new IOException("Android startet die Aufnahme nicht, vielleicht läuft noch eine andere");
        int count = source.read(heard, 0, heard.length);
        if (count <= 0) throw new IOException("Das Mikrofon liefert nichts (" + count + ")");
        return count;
    }

    /** When and why the microphone failed the last time since the app started, or null. */
    static String trouble() {
        return trouble;
    }

    /** Returns when nothing plays or records any more. Closing the server alone would leave the thread in accept(), and the name taken. */
    @Override
    public void close() throws IOException {
        try {
            Os.shutdown(server.getFileDescriptor(), OsConstants.SHUT_RDWR);
        } catch (ErrnoException ignored) {
            // it is closed below
        }
        server.close();
        synchronized (clients) {
            closed = true;
            for (LocalSocket client : clients) hangUp(client);
            try {
                while (!clients.isEmpty()) clients.wait();
            } catch (InterruptedException e) {
                Thread.currentThread().interrupt();
            }
        }
    }
}
