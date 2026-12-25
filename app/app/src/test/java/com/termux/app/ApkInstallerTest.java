package com.termux.app;

import static org.robolectric.Shadows.shadowOf;

import android.app.Application;
import android.content.Intent;
import android.content.pm.PackageInstaller;
import android.net.Uri;
import android.os.Looper;

import org.junit.Assert;
import org.junit.Before;
import org.junit.Rule;
import org.junit.Test;
import org.junit.rules.TemporaryFolder;
import org.junit.runner.RunWith;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;
import org.robolectric.shadows.ShadowToast;

import java.io.File;
import java.io.FileOutputStream;
import java.io.OutputStream;
import java.util.List;

@RunWith(RobolectricTestRunner.class)
@Config(application = Application.class)
public class ApkInstallerTest {

    @Rule
    public TemporaryFolder folder = new TemporaryFolder();

    private Application context;

    @Before
    public void setUp() {
        context = RuntimeEnvironment.getApplication();
    }

    private File file(String name) throws Exception {
        File file = folder.newFile(name);
        try (OutputStream out = new FileOutputStream(file)) {
            out.write(new byte[]{1, 2, 3});
        }
        return file;
    }

    private List<PackageInstaller.SessionInfo> sessions() {
        return context.getPackageManager().getPackageInstaller().getAllSessions();
    }

    private void open(File file, String action) throws Exception {
        new TermuxOpenReceiver().onReceive(context, new Intent(action, Uri.fromFile(file)).putExtra("content-type",
            file.getName().endsWith(".apk") ? ApkInstaller.MIME_TYPE : "text/plain"));
        for (int i = 0; i < 50 && sessions().isEmpty(); i++) Thread.sleep(20);   // install() has a thread of its own
    }

    private static Intent report(int status) {
        return new Intent().putExtra(PackageInstaller.EXTRA_STATUS, status)
            .putExtra(PackageInstaller.EXTRA_STATUS_MESSAGE, "the reason")
            .putExtra(PackageInstaller.EXTRA_PACKAGE_NAME, "com.example");
    }

    private String toastAfter(Intent report) {
        ShadowToast.reset();
        new ApkInstaller().onReceive(context, report);
        shadowOf(Looper.getMainLooper()).idle();
        return ShadowToast.getTextOfLatestToast();
    }

    @Test
    public void testViewOfAnApkGoesToThePackageInstaller() throws Exception {
        open(file("app.apk"), Intent.ACTION_VIEW);
        Assert.assertEquals(1, sessions().size());
        Assert.assertNull("no other app gets the file", shadowOf(context).getNextStartedActivity());
    }

    @Test
    public void testOtherFilesAndSendingGoToOtherAppsAsBefore() throws Exception {
        open(file("notes.txt"), Intent.ACTION_VIEW);
        Assert.assertEquals(Intent.ACTION_VIEW, shadowOf(context).getNextStartedActivity().getAction());
        open(file("app.apk"), Intent.ACTION_SEND);
        Assert.assertEquals(Intent.ACTION_SEND, shadowOf(context).getNextStartedActivity().getAction());
        Assert.assertTrue(sessions().isEmpty());
    }

    @Test
    public void testMissingFileLeavesNoSession() {
        ApkInstaller.install(context, new File(folder.getRoot(), "missing.apk"));
        shadowOf(Looper.getMainLooper()).idle();
        Assert.assertTrue(sessions().isEmpty());
        Assert.assertTrue(ShadowToast.getTextOfLatestToast().contains("missing.apk"));
    }

    @Test
    public void testTheQuestionOfAndroidIsShown() {
        Intent question = new Intent("the.question");
        new ApkInstaller().onReceive(context, report(PackageInstaller.STATUS_PENDING_USER_ACTION).putExtra(Intent.EXTRA_INTENT, question));
        Intent started = shadowOf(context).getNextStartedActivity();
        Assert.assertEquals("the.question", started.getAction());
        Assert.assertTrue((started.getFlags() & Intent.FLAG_ACTIVITY_NEW_TASK) != 0);
    }

    @Test
    public void testTheResultIsNamed() {
        Assert.assertTrue(toastAfter(report(PackageInstaller.STATUS_SUCCESS)).contains("com.example"));
        Assert.assertTrue(toastAfter(report(PackageInstaller.STATUS_FAILURE_CONFLICT)).contains("the reason"));
        Assert.assertNull("the user said no and knows it", toastAfter(report(PackageInstaller.STATUS_FAILURE_ABORTED)));
    }

}
