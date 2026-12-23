package app.quiet.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.isSystemInDarkTheme
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.text.BasicSecureTextField
import androidx.compose.foundation.text.BasicText
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.input.InputTransformation
import androidx.compose.foundation.text.input.TextFieldDecorator
import androidx.compose.foundation.text.input.TextFieldLineLimits
import androidx.compose.foundation.text.input.TextFieldState
import androidx.compose.foundation.text.input.maxLengthTrim
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.draw.drawWithCache
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Outline
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.isSensitiveData
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.Font
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.LayoutDirection
import androidx.compose.ui.unit.TextUnit
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import app.quiet.R
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.sin

/** Ink on paper, like the Kindle. In dark mode they swap. */
data class Colors(val ink: Color, val paper: Color, val grey: Color)

val Light = Colors(Color.Black, Color.White, Color(0xFF616161))
val Dark = Colors(Color(0xFFF2F2F2), Color.Black, Color(0xFFA0A0A0))
val LocalColors = staticCompositionLocalOf { Light }
val c: Colors @Composable get() = LocalColors.current

@Composable fun systemColors() = if (isSystemInDarkTheme()) Dark else Light

private val Pixel = FontFamily(Font(R.font.vt323))
private val Mono = FontFamily(Font(R.font.space_mono), Font(R.font.space_mono_bold, FontWeight.Bold))

/** A pixel headline or label, always in capitals. */
@Composable
fun Big(text: String, size: TextUnit, modifier: Modifier = Modifier, color: Color = c.ink, lines: Int = Int.MAX_VALUE, align: TextAlign? = null) =
    BasicText(text.uppercase(), modifier, TextStyle(color = color, fontFamily = Pixel, fontSize = size, lineHeight = size, textAlign = align ?: TextAlign.Start),
        maxLines = lines, overflow = TextOverflow.Ellipsis)

@Composable
fun Body(text: String, modifier: Modifier = Modifier, color: Color = c.ink, size: TextUnit = 14.sp, lines: Int = Int.MAX_VALUE, bold: Boolean = false) =
    BasicText(text, modifier, TextStyle(color = color, fontFamily = Mono, fontSize = size, lineHeight = size * 1.5, fontWeight = if (bold) FontWeight.Bold else null),
        maxLines = lines, overflow = TextOverflow.Ellipsis)

/** A rectangle with one pixel missing at each corner. */
class Notched(private val n: Dp = 4.dp) : Shape {
    override fun createOutline(size: Size, layoutDirection: LayoutDirection, density: Density): Outline {
        val p = with(density) { n.toPx() }
        return Outline.Generic(Path().apply {
            addRect(Rect(p, 0f, size.width - p, size.height))
            addRect(Rect(0f, p, size.width, size.height - p))
        })
    }
}

@Composable
fun Tag(text: String, modifier: Modifier = Modifier) =
    Box(modifier.clip(Notched()).background(c.ink).padding(horizontal = 12.dp, vertical = 5.dp)) { Big(text, 20.sp, color = c.paper) }

@Composable
fun Button(text: String, modifier: Modifier = Modifier, solid: Boolean = true, enabled: Boolean = true, onClick: () -> Unit) {
    val fill = if (!solid) c.paper else if (enabled) c.ink else c.grey
    Box(
        modifier.clip(Notched()).background(c.ink).padding(if (solid) 0.dp else 2.dp).clip(Notched()).background(fill)
            .clickable(enabled = enabled, role = Role.Button, onClick = onClick)
            .heightIn(min = if (solid) 50.dp else 46.dp).padding(horizontal = 18.dp),
        contentAlignment = Alignment.Center,
    ) { Big(text, 23.sp, color = if (solid) c.paper else c.ink, lines = 1) }
}

@Composable
fun Dashes(modifier: Modifier = Modifier) {
    val ink = c.ink
    Spacer(modifier.fillMaxWidth().height(2.dp).drawBehind {
        drawLine(ink, Offset(0f, size.height / 2), Offset(size.width, size.height / 2), size.height,
            pathEffect = PathEffect.dashPathEffect(floatArrayOf(7.dp.toPx(), 4.dp.toPx())))
    })
}

@Composable
fun Field(state: TextFieldState, hint: String, max: Int, secret: Boolean = false, digits: Boolean = false) {
    val style = TextStyle(color = c.ink, fontFamily = Mono, fontSize = 15.sp)
    val limit = InputTransformation.maxLengthTrim(max)
    val frame = TextFieldDecorator { inner ->
        Box(Modifier.border(2.dp, c.ink).padding(horizontal = 12.dp, vertical = 13.dp)) {
            if (state.text.isEmpty()) Body(hint, color = c.grey, size = 15.sp, lines = 1)
            inner()
        }
    }
    val box = Modifier.fillMaxWidth().semantics { isSensitiveData = true }
    // Hidden as you type, and can't be copied out again
    if (secret) BasicSecureTextField(state, box, textStyle = style, inputTransformation = limit,
        cursorBrush = SolidColor(c.ink), decorator = frame)
    // Not something a keyboard should learn or suggest
    else BasicTextField(state, box, textStyle = style, inputTransformation = limit, lineLimits = TextFieldLineLimits.SingleLine,
        keyboardOptions = KeyboardOptions(autoCorrectEnabled = false, keyboardType = if (digits) KeyboardType.Number else KeyboardType.Password),
        cursorBrush = SolidColor(c.ink), decorator = frame)
}

/** The night over the lake, in dots: brighter means bigger. Drawn once. */
@Composable
fun NightSky(modifier: Modifier) = Spacer(modifier.drawWithCache {
    val step = 5.dp.toPx()
    val w = size.width
    val h = size.height
    val dots = Path()
    val mx = w * .74f
    val my = h * .42f
    val r = h * .17f
    val shore = h * .80f
    var y = step / 2
    var row = 0
    while (y < h) {
        var x = if (row % 2 == 0) step / 2 else step
        while (x < w) {
            val u = x / w
            val far = h * (.62f - .10f * sin(u * 7f + 1f) - .05f * sin(u * 17f))
            val near = h * (.74f - .05f * sin(u * 11f + 4f))
            val d = hypot(x - mx, y - my)
            val light = when {
                y > shore -> (exp(-((x - mx) / (r * 1.1f)).let { it * it }) * .9f + .10f) * (if (row % 3 == 0) .35f else 1f)
                y > near -> 0f
                y > far -> .16f + .12f * (1 - (y - far) / (near - far + 1))
                d < r -> 1f
                else -> .55f * exp(-(d - r) / (h * .28f)) + .05f
            }
            val rad = step * .52f * light.coerceIn(0f, 1f).let { kotlin.math.sqrt(it) }
            if (rad > step * .10f) dots.addOval(Rect(Offset(x, y), rad))
            x += step
        }
        y += step * .87f
        row++
    }
    onDrawBehind {
        drawRect(Color.Black)
        drawPath(dots, Color.White)
    }
})
