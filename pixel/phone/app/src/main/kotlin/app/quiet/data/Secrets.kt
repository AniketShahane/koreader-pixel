package app.quiet.data

import android.content.Context
import org.json.JSONObject
import java.io.File

data class Keys(
    val address: String = "",  // of the script
    val phone: String = "",    // lets this phone write to it
    val kindle: String = "",   // lets the Kindle read it
    val seal: String = "",     // locks the messages; only this phone and the Kindle have it
    val claude: String = "",
) {
    val connected get() = phone.isNotEmpty()
    override fun toString() = "Keys" // never in a log
}

/** Keeps the keys in one file, locked by a key that can't leave the phone's security chip. */
class Secrets(context: Context) {
    private val file = File(context.noBackupFilesDir, "keys")
    private val chip = ChipKey("quiet")

    fun load(): Keys = runCatching {
        val o = JSONObject(chip.read(file).decodeToString())
        Keys(o.optString("address"), o.optString("phone"), o.optString("kindle"), o.optString("seal"), o.optString("claude"))
    }.getOrDefault(Keys())

    fun save(k: Keys) {
        val o = JSONObject().put("address", k.address).put("phone", k.phone).put("kindle", k.kindle)
            .put("seal", k.seal).put("claude", k.claude)
        chip.write(file, o.toString().toByteArray())
    }

    fun forget() {
        file.delete()
        chip.forget()
    }
}
