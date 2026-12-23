package app.quiet.data

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import org.json.JSONObject
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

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

    fun load(): Keys = runCatching {
        val raw = file.readBytes()
        val cipher = Cipher.getInstance(MODE)
        cipher.init(Cipher.DECRYPT_MODE, chipKey(), GCMParameterSpec(128, raw, 0, 12))
        val o = JSONObject(cipher.doFinal(raw, 12, raw.size - 12).decodeToString())
        Keys(o.optString("address"), o.optString("phone"), o.optString("kindle"), o.optString("seal"), o.optString("claude"))
    }.getOrDefault(Keys())

    fun save(k: Keys) {
        val o = JSONObject().put("address", k.address).put("phone", k.phone).put("kindle", k.kindle)
            .put("seal", k.seal).put("claude", k.claude)
        val cipher = Cipher.getInstance(MODE)
        cipher.init(Cipher.ENCRYPT_MODE, chipKey())
        val tmp = File(file.path + ".new")
        tmp.writeBytes(cipher.iv + cipher.doFinal(o.toString().toByteArray()))
        check(tmp.renameTo(file) && load() == k)
    }

    fun forget() {
        file.delete()
        KeyStore.getInstance(STORE).apply { load(null) }.deleteEntry(NAME)
    }

    private fun chipKey(): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        (store.getKey(NAME, null) as? SecretKey)?.let { return it }
        // The separate security chip if the phone has one, else the processor's secure part
        return try { newKey(strongBox = true) } catch (_: StrongBoxUnavailableException) { newKey(strongBox = false) }
    }

    private fun newKey(strongBox: Boolean): SecretKey =
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).apply {
            init(
                KeyGenParameterSpec.Builder(NAME, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256).setIsStrongBoxBacked(strongBox).build()
            )
        }.generateKey()

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val NAME = "quiet"
        const val MODE = "AES/GCM/NoPadding"
    }
}
