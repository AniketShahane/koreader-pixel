package app.quiet.data

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.security.keystore.StrongBoxUnavailableException
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** Locks a small file with a key that can't leave the phone's security chip. */
class ChipKey(private val name: String) {
    fun read(file: File): ByteArray {
        val raw = file.readBytes()
        val cipher = Cipher.getInstance(MODE)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw, 0, 12))
        return cipher.doFinal(raw, 12, raw.size - 12)
    }

    fun write(file: File, inside: ByteArray) {
        val cipher = Cipher.getInstance(MODE)
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val tmp = File(file.path + ".new")
        tmp.writeBytes(cipher.iv + cipher.doFinal(inside))
        check(tmp.renameTo(file) && read(file).contentEquals(inside))
    }

    fun forget() = KeyStore.getInstance(STORE).apply { load(null) }.deleteEntry(name)

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        (store.getKey(name, null) as? SecretKey)?.let { return it }
        // The separate security chip if the phone has one, else the processor's secure part
        return try { newKey(strongBox = true) } catch (_: StrongBoxUnavailableException) { newKey(strongBox = false) }
    }

    private fun newKey(strongBox: Boolean): SecretKey =
        KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).apply {
            init(
                KeyGenParameterSpec.Builder(name, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256).setIsStrongBoxBacked(strongBox).build()
            )
        }.generateKey()

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val MODE = "AES/GCM/NoPadding"
    }
}
