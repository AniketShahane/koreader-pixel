package app.quiet.core

import java.security.SecureRandom
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.SecretKeyFactory
import javax.crypto.spec.GCMParameterSpec
import javax.crypto.spec.PBEKeySpec
import javax.crypto.spec.SecretKeySpec

/** The same locks as frontend/pixel/secure.lua on the Kindle. */
object Seal {
    const val ROUNDS = 200_000
    private val random = SecureRandom()

    fun bytes(n: Int) = ByteArray(n).also(random::nextBytes)
    fun hex(b: ByteArray) = b.joinToString("") { "%02x".format(it) }
    fun unhex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()

    /** Base64 of nonce, sealed text and tag. [about] is not hidden, but can't be changed. */
    fun seal(key: ByteArray, text: String, about: String): String {
        val nonce = bytes(12)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, nonce))
        cipher.updateAAD(about.toByteArray())
        return Base64.getEncoder().encodeToString(nonce + cipher.doFinal(text.toByteArray()))
    }

    /** Fails if anything was changed. */
    fun open(key: ByteArray, sealed: String, about: String): String {
        val raw = Base64.getDecoder().decode(sealed)
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(key, "AES"), GCMParameterSpec(128, raw, 0, 12))
        cipher.updateAAD(about.toByteArray())
        return cipher.doFinal(raw, 12, raw.size - 12).decodeToString()
    }

    /** A name for a message that says nothing about it, but stays the same. */
    fun name(key: ByteArray, what: String): String {
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(SecretKeySpec(key, "HmacSHA256"))
        return hex(mac.doFinal("quiet-id|$what".toByteArray())).take(24)
    }

    fun stretch(code: String, salt: String): ByteArray =
        SecretKeyFactory.getInstance("PBKDF2WithHmacSHA256")
            .generateSecret(PBEKeySpec(code.toCharArray(), salt.toByteArray(), ROUNDS, 256)).encoded
}

/**
 * The code you type on the Kindle: 16 characters without look-alikes. The first 16 bits
 * are the end of the phone's address, the other 64 are random and lock the answer.
 */
object PairCode {
    private const val ALPHABET = "0123456789ABCDEFGHJKMNPQRSTVWXYZ"

    fun make(address: ByteArray, secret: ByteArray = Seal.bytes(8)): String {
        require(address.size == 4 && secret.size == 8)
        val bits = (address.takeLast(2) + secret.toList()).joinToString("") {
            (it.toInt() and 0xFF).toString(2).padStart(8, '0')
        }
        return bits.chunked(5).joinToString("") { ALPHABET[it.toInt(2)].toString() }
    }

    fun pretty(code: String) = code.chunked(4).joinToString(" ")

    /** What the phone answers: a salt, and the feed locked with the code. */
    fun answer(code: String, feed: String): String {
        val salt = Seal.hex(Seal.bytes(16))
        return salt + "." + Seal.seal(Seal.stretch(code, salt), feed, "quiet-pair-1|$salt")
    }
}
