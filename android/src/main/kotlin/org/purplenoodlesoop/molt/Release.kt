package org.purplenoodlesoop.molt

import org.bouncycastle.crypto.digests.SHA256Digest
import org.bouncycastle.crypto.params.Ed25519PublicKeyParameters
import org.bouncycastle.crypto.params.MLDSAParameters
import org.bouncycastle.crypto.params.MLDSAPublicKeyParameters
import org.bouncycastle.crypto.signers.Ed25519Signer
import org.bouncycastle.crypto.signers.MLDSASigner
import org.bouncycastle.util.encoders.Base64
import org.bouncycastle.util.encoders.Hex

class Refused(reason: String) : Exception(reason)

/**
 * A release its owner signed, twice: with Ed25519 and with ML-DSA-65. A
 * document is accepted only in its one exact form, and only when both keys
 * together have the digest pinned in the app and both signatures hold.
 */
data class Release(
    val app: String,
    val platform: String,
    val build: Long,
    val version: String,
    val file: String,
    val size: Long,
    val sha256: String,
) {
    companion object {
        private val form = Regex(
            """\Amolt/v1 release\n""" +
                """(app ([A-Za-z0-9._-]+)\n""" +
                """platform (macos|android)\n""" +
                """build ([1-9][0-9]{0,17})\n""" +
                """version ([0-9A-Za-z.+-]+)\n""" +
                """file ([A-Za-z0-9][A-Za-z0-9._-]*)\n""" +
                """size ([1-9][0-9]{0,11})\n""" +
                """sha256 ([0-9a-f]{64})\n)\n""" +
                """ed25519 ([A-Za-z0-9+/=]+) ([A-Za-z0-9+/=]+)\n""" +
                """ml-dsa-65 ([A-Za-z0-9+/=]+) ([A-Za-z0-9+/=]+)\n\z""",
        )
        private const val LARGEST = 16 * 1024

        fun read(document: ByteArray, pin: String): Release {
            if (document.size > LARGEST) throw Refused("malformed document")
            val match = form.find(String(document, Charsets.ISO_8859_1))
                ?: throw Refused("malformed document")
            val part = match.groupValues.drop(1)
            val (classicalKey, classicalSignature, quantumKey, quantumSignature) = try {
                part.drop(8).map(Base64::decode)
            } catch (error: RuntimeException) {
                throw Refused("malformed document")
            }
            val keys = "molt/v1 keys\u0000".toByteArray() + classicalKey + quantumKey
            if (classicalKey.size != 32 || quantumKey.size != 1952 || digest(keys) != pin) {
                throw Refused("keys are not the pinned ones")
            }
            val message = "molt/v1 release\u0000${part[0]}".toByteArray()
            if (!classical(classicalKey, classicalSignature, message) ||
                !quantum(quantumKey, quantumSignature, message)
            ) {
                throw Refused("bad signature")
            }
            return Release(
                app = part[1],
                platform = part[2],
                build = part[3].toLong(),
                version = part[4],
                file = part[5],
                size = part[6].toLong(),
                sha256 = part[7],
            )
        }

        private fun classical(key: ByteArray, signature: ByteArray, message: ByteArray): Boolean =
            Ed25519Signer().run {
                init(false, Ed25519PublicKeyParameters(key))
                update(message, 0, message.size)
                verifySignature(signature)
            }

        private fun quantum(key: ByteArray, signature: ByteArray, message: ByteArray): Boolean =
            MLDSASigner().run {
                init(false, MLDSAPublicKeyParameters(MLDSAParameters.ml_dsa_65, key))
                update(message, 0, message.size)
                verifySignature(signature)
            }

        private fun digest(bytes: ByteArray): String = SHA256Digest().run {
            update(bytes, 0, bytes.size)
            hex(this)
        }

        fun hex(digest: SHA256Digest): String =
            Hex.toHexString(ByteArray(digest.digestSize).also { digest.doFinal(it, 0) })
    }
}

/**
 * Hands every byte of [from] to [to] and refuses unless they are, in the end,
 * the file [release] describes.
 */
fun copyChecked(release: Release, from: java.io.InputStream, to: java.io.OutputStream) {
    val digest = SHA256Digest()
    val buffer = ByteArray(1 shl 16)
    var size = 0L
    while (size <= release.size) {
        val read = from.read(buffer)
        if (read < 0) break
        digest.update(buffer, 0, read)
        to.write(buffer, 0, read)
        size += read
    }
    if (size != release.size || Release.hex(digest) != release.sha256) {
        throw Refused("the file is not the one described")
    }
}
