package app.quiet

import app.quiet.data.Updates
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException

class UpdatesTest {
    @Test fun `only this project's releases`() {
        assertTrue(Updates.allowed(Updates.app(20)))
        assertTrue(Updates.allowed("https://release-assets.githubusercontent.com/github-production-release-asset/1/2?sp=r"))
        for (bad in listOf(
            "http" + Updates.app(20).removePrefix("https"), "", "https://github.com/someone/else/releases/download/quiet-app/Quiet-1.20.apk",
            "https://github.com.evil.com/a", "https://github.com@evil.com/a", "https://evil.com/release-assets.githubusercontent.com",
            Updates.PAGE + "/../../../../someone/else", "https://release-assets.githubusercontent.com:8443/a", Updates.PAGE + "-other/a",
        )) assertFalse(bad, Updates.allowed(bad))
    }

    @Test fun `a version is only ever a number`() {
        assertEquals(20, Updates.version("20\n"))
        for (bad in listOf("", "0", "-1", "1.20", "20 21", "9999999999", "../20", "<html>")) assertThrows(bad, IOException::class.java) { Updates.version(bad) }
    }
}
