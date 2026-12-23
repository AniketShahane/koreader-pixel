package app.quiet

import android.app.Application

class QuietApp : Application() {
    val engine by lazy { Engine(this) }
}
