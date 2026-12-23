package app.quiet

import android.app.Application
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.drawable.Icon
import androidx.core.graphics.createBitmap
import app.quiet.domain.Snapshot
import app.quiet.notify.Listener
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config
import org.robolectric.annotation.GraphicsMode
import java.util.Base64

/** The logo in the status bar, as Android draws it, turned into dots for the Kindle. */
@RunWith(RobolectricTestRunner::class)
@GraphicsMode(GraphicsMode.Mode.NATIVE)
@Config(sdk = [36], application = Application::class)
class LogoTest {
    private val app = RuntimeEnvironment.getApplication()
    private fun dot(b: ByteArray, x: Int, y: Int) = b[(y * 48 + x) / 8].toInt() shr (7 - x % 8) and 1

    @Test fun `a drawn logo`() {
        val text = Listener.drawLogo(app, Icon.createWithResource(app, R.drawable.icon_dots))
        assertEquals(Snapshot.LOGO_CHARS, text.length)
    }

    @Test fun `a ring keeps its hole`() {
        val picture = createBitmap(72, 72)
        Canvas(picture).drawCircle(36f, 36f, 20f, Paint().apply { style = Paint.Style.STROKE; strokeWidth = 8f })
        val ring = Base64.getDecoder().decode(Listener.drawLogo(app, Icon.createWithBitmap(picture)))
        assertEquals(listOf(0, 1, 0, 1, 0), listOf(dot(ring, 0, 0), dot(ring, 24, 2), dot(ring, 24, 24), dot(ring, 2, 24), dot(ring, 47, 47)))
    }

    @Test fun `an empty one`() = assertEquals("", Listener.drawLogo(app, Icon.createWithBitmap(createBitmap(24, 24))))
}
