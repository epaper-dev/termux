package com.termux.app;

import android.app.PendingIntent;
import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageInstaller;

import com.termux.R;
import com.termux.shared.logger.Logger;

import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;

/**
 * Hands an APK to the package installer of Android, which asks the user before it installs anything.
 * Termux reads the file itself, so no other app gets access to the files of Termux and `allow-external-apps` can stay off.
 * As a receiver it gets what the package installer reports about the installation.
 */
public class ApkInstaller extends BroadcastReceiver {

    static final String MIME_TYPE = "application/vnd.android.package-archive";

    private static final String LOG_TAG = "ApkInstaller";

    /** Copies the whole APK: not for the main thread. */
    static void install(Context context, File apk) {
        PackageInstaller installer = context.getPackageManager().getPackageInstaller();
        int sessionId = -1;
        try {
            sessionId = installer.createSession(new PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL));
            try (PackageInstaller.Session session = installer.openSession(sessionId)) {
                writeApk(session, apk);
                // Not immutable: the package installer adds its report to the intent.
                PendingIntent report = PendingIntent.getBroadcast(context, sessionId, new Intent(context, ApkInstaller.class), 0);
                session.commit(report.getIntentSender());
            }
        } catch (IOException | RuntimeException e) {
            Logger.logStackTraceWithMessage(LOG_TAG, "Failed to hand over \"" + apk + "\"", e);
            showFailure(context, e.getMessage());
            if (sessionId != -1) abandon(installer, sessionId);
        }
    }

    private static void writeApk(PackageInstaller.Session session, File apk) throws IOException {
        try (InputStream in = new FileInputStream(apk); OutputStream out = session.openWrite("base.apk", 0, apk.length())) {
            byte[] buffer = new byte[65536];
            int count;
            while ((count = in.read(buffer)) != -1) out.write(buffer, 0, count);
            session.fsync(out);
        }
    }

    private static void abandon(PackageInstaller installer, int sessionId) {
        try {
            installer.abandonSession(sessionId);
        } catch (RuntimeException e) {
            Logger.logDebug(LOG_TAG, "Session " + sessionId + " is gone already: " + e.getMessage());
        }
    }

    @Override
    public void onReceive(Context context, Intent intent) {
        int status = intent.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE);
        String message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE);
        Logger.logDebug(LOG_TAG, "Status " + status + " of the package installer: " + message);
        switch (status) {
            case PackageInstaller.STATUS_PENDING_USER_ACTION:
                Intent question = intent.getParcelableExtra(Intent.EXTRA_INTENT);
                if (question != null) context.startActivity(question.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK));
                break;
            case PackageInstaller.STATUS_SUCCESS:
                Logger.showToast(context, context.getString(R.string.msg_apk_installed,
                    intent.getStringExtra(PackageInstaller.EXTRA_PACKAGE_NAME)), true);
                break;
            case PackageInstaller.STATUS_FAILURE_ABORTED:   // the user said no
                break;
            default:
                showFailure(context, message);
        }
    }

    private static void showFailure(Context context, String message) {
        Logger.logErrorAndShowToast(context, LOG_TAG, context.getString(R.string.error_apk_not_installed, message));
    }

}
