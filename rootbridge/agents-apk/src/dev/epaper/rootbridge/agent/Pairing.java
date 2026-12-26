package dev.epaper.rootbridge.agent;

import android.content.Context;
import android.content.SharedPreferences;

import java.math.BigInteger;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;

/**
 * The secret that Termux shows with every request. The app makes it when the user allows Termux to use the app, or root brings one (RootPairing);
 * a new one replaces the old one.
 * The agent runs under the number of the app and can read it: it only opens this app, where the agent is already.
 */
final class Pairing {
    private static final String SECRET = "secret";

    private Pairing() {
    }

    static boolean exists(Context context) {
        return store(context).contains(SECRET);
    }

    static boolean fits(Context context, String secret) {
        String known = store(context).getString(SECRET, null);
        return known != null && secret != null
                && MessageDigest.isEqual(known.getBytes(StandardCharsets.UTF_8), secret.getBytes(StandardCharsets.UTF_8));
    }

    static String renew(Context context) {
        String secret = String.format("%064x", new BigInteger(256, new SecureRandom()));
        set(context, secret);
        return secret;
    }

    static void set(Context context, String secret) {
        store(context).edit().putString(SECRET, secret).commit();
    }

    /** Four digits that Termux and the app show, so that the user sees that both mean the same request. */
    static String code(String token) {
        return String.format("%04d", Long.parseLong(token.substring(0, 8), 16) % 10000);
    }

    private static SharedPreferences store(Context context) {
        return context.getSharedPreferences("pairing", Context.MODE_PRIVATE);
    }
}
