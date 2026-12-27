package com.termux.app;

import static org.robolectric.Shadows.shadowOf;

import android.app.Application;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.content.pm.ResolveInfo;
import android.speech.RecognizerIntent;

import com.termux.app.assist.PttAssistActivity;
import com.termux.shared.termux.TermuxConstants.TERMUX_APP.TERMUX_SERVICE;

import org.junit.Assert;
import org.junit.Test;
import org.junit.runner.RunWith;
import org.robolectric.Robolectric;
import org.robolectric.RobolectricTestRunner;
import org.robolectric.RuntimeEnvironment;
import org.robolectric.annotation.Config;

@RunWith(RobolectricTestRunner.class)
@Config(application = Application.class)
public class PttAssistActivityTest {

    private static void assertStartsPtt(String action) {
        ResolveInfo found = RuntimeEnvironment.getApplication().getPackageManager()
            .resolveActivity(new Intent(action), PackageManager.MATCH_DEFAULT_ONLY);
        Assert.assertNotNull(action, found);
        Assert.assertEquals(action, PttAssistActivity.class.getName(), found.activityInfo.name);
    }

    /** What Android starts on a long press of the key of a wired headset (MediaSessionService.startVoiceInput). */
    @Test
    public void testHeadsetKeyStartsPtt() {
        assertStartsPtt(RecognizerIntent.ACTION_WEB_SEARCH);                // unlocked
        assertStartsPtt(RecognizerIntent.ACTION_VOICE_SEARCH_HANDS_FREE);   // locked, or the screen is off
    }

    @Test
    public void testAssistStartsPtt() {
        assertStartsPtt(Intent.ACTION_ASSIST);
    }

    @Test
    public void testRunsPttAndCloses() {
        PttAssistActivity activity = Robolectric.buildActivity(PttAssistActivity.class).create().get();
        Assert.assertTrue(activity.isFinishing());
        Intent started = shadowOf(RuntimeEnvironment.getApplication()).getNextStartedService();
        Assert.assertEquals("ptt", started.getData().getLastPathSegment());
        Assert.assertArrayEquals(new String[]{"toggle"}, started.getStringArrayExtra(TERMUX_SERVICE.EXTRA_ARGUMENTS));
    }
}
