package dev.epaper.rootbridge.agent;

import android.content.Intent;
import android.os.SystemClock;

import java.io.Closeable;
import java.io.DataInputStream;
import java.io.IOException;
import java.io.OutputStream;
import java.net.InetSocketAddress;
import java.net.Socket;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;

/**
 * The connection to the program in Termux that asked for something (termux/lib/rootbridge-app-run.py). It waits on a port of 127.0.0.1 and
 * knows the app by the token. After that both sides send frames: the kind (1 byte), the length (4 bytes) and the data. A session does not use
 * this class: guest/session.py connects by itself.
 */
final class Link implements Closeable {
    static final char INPUT = 'i', INPUT_END = 'e', OUTPUT = 'o', ERROR = 'x', STATUS = 'q';
    private static final int MAX_FRAME = 1 << 20;

    private final Socket socket = new Socket();
    private final DataInputStream in;
    private final OutputStream out;

    Link(Intent intent) throws IOException {
        try {
            socket.connect(new InetSocketAddress("127.0.0.1", port(intent)), 5000);
            socket.setTcpNoDelay(true);
            in = new DataInputStream(socket.getInputStream());
            out = socket.getOutputStream();
            out.write((token(intent) + "\n").getBytes(StandardCharsets.UTF_8));
        } catch (IOException | RuntimeException e) {
            socket.close();
            throw e;
        }
    }

    static int port(Intent intent) {
        return intent.getIntExtra("port", 0);
    }

    static String token(Intent intent) throws IOException {
        String token = intent.getStringExtra("token");
        if (token == null || !token.matches("[0-9a-f]{64}")) throw new IOException("Auftrag ohne gültiges Token");
        return token;
    }

    /** Copies the input that Termux sends, up to its end. Without the end the connection broke: EOFException. */
    void copyInput(OutputStream target) throws IOException {
        while (true) {
            byte kind = in.readByte();
            byte[] data = data();
            if (kind == INPUT_END) return;
            if (kind == INPUT) target.write(data);
        }
    }

    private byte[] data() throws IOException {
        int length = in.readInt();
        if (length < 0 || length > MAX_FRAME) throw new IOException("Auftrag zu groß");
        byte[] data = new byte[length];
        in.readFully(data);
        return data;
    }

    void waitForEnd() throws IOException {
        while (in.read() >= 0) ;
    }

    void send(char kind, byte[] data, int length) throws IOException {
        out.write(ByteBuffer.allocate(5 + length).put((byte) kind).putInt(length).put(data, 0, length).array());
    }

    void end(int status, char kind, String text) throws IOException {
        byte[] data = text.getBytes(StandardCharsets.UTF_8);
        send(kind, data, data.length);
        send(STATUS, new byte[]{(byte) status}, 1);
    }

    /** Waits until Termux has read the last frame and hung up: closing with input unread would throw that frame away. */
    @Override
    public void close() throws IOException {
        try {
            socket.shutdownOutput();
            socket.setSoTimeout(5000);
            long end = SystemClock.elapsedRealtime() + 10000;
            byte[] rest = new byte[65536];
            while (SystemClock.elapsedRealtime() < end && in.read(rest) > 0) ;
        } finally {
            socket.close();
        }
    }
}
