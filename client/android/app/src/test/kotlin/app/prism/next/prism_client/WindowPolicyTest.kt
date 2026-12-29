package app.prism.next.prism_client

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class WindowPolicyTest {
    @Test fun recentsFollowScreenshotProtectionInBothDirections() {
        for (secure in listOf(false, true, false)) {
            val policy = CapturePolicy(secure)
            assertEquals(secure, policy.flagSecure)
            if (secure) assertFalse(policy.recentsScreenshotEnabled)
            else assertTrue(policy.recentsScreenshotEnabled)
        }
    }

    @Test fun taskAndWindowUseTheSelectedPaneEvenWhenSystemThemeDiffers() {
        assertEquals(R.color.prism_pane_light, taskPane(dark = false))
        assertEquals(R.color.prism_pane_dark, taskPane(dark = true))
    }
}
