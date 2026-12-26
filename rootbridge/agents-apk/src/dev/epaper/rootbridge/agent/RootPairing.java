package dev.epaper.rootbridge.agent;

import android.content.ContentProvider;
import android.content.ContentValues;
import android.database.Cursor;
import android.net.Uri;
import android.os.Binder;
import android.os.Bundle;

/**
 * The pairing where Rootbridge has root (rootbridge-agent-start.sh): root brings the secret itself, so the user is not asked. A provider, because
 * Android tells it who calls; a service does not get to know that.
 */
public final class RootPairing extends ContentProvider {
    private static final int ROOT = 0;

    @Override
    public Bundle call(String method, String secret, Bundle extras) {
        if (Binder.getCallingUid() != ROOT) throw new SecurityException("Nur für Root");
        if (!method.equals("pair") || secret == null || !secret.matches("[0-9a-f]{64}")) throw new IllegalArgumentException("Kein Geheimnis");
        Pairing.set(getContext(), secret);
        Bundle answer = new Bundle();
        answer.putBoolean("paired", true);
        return answer;
    }

    @Override
    public boolean onCreate() {
        return true;
    }

    @Override
    public Cursor query(Uri uri, String[] columns, String where, String[] values, String order) {
        return null;
    }

    @Override
    public String getType(Uri uri) {
        return null;
    }

    @Override
    public Uri insert(Uri uri, ContentValues values) {
        return null;
    }

    @Override
    public int delete(Uri uri, String where, String[] values) {
        return 0;
    }

    @Override
    public int update(Uri uri, ContentValues values, String where, String[] arguments) {
        return 0;
    }
}
