package org.purplenoodlesoop.molt

import java.io.ByteArrayOutputStream
import java.io.File
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class ReleaseTest {
    private val vectors = File(System.getProperty("molt.vectors") ?: "../vectors")
    private val pin = File(vectors, "pin").readText().trim()
    private val signed = File(vectors, "signed.txt").readBytes()
    private val file = File(vectors, "example.bin").readBytes()

    private fun refuses(what: String, work: () -> Unit) {
        assertThrows(what, Refused::class.java) { work() }
    }

    @Test
    fun readsWhatTheSigningToolWrites() {
        val release = Release.read(signed, pin)
        assertEquals("org.example.notes", release.app)
        assertEquals(41L, release.build)
        assertEquals("example.bin", release.file)
        val copy = ByteArrayOutputStream()
        copyChecked(release, file.inputStream(), copy)
        assertArrayEquals(file, copy.toByteArray())
    }

    @Test
    fun refusesADocumentWithAnyByteChanged() {
        val places = (0 until 220) + (0 until 200).map { it * signed.size / 200 }
        for (place in places) {
            val changed = signed.copyOf()
            changed[place] = if (changed[place] == 'A'.code.toByte()) 'B'.code.toByte() else 'A'.code.toByte()
            refuses("byte $place") { Release.read(changed, pin) }
        }
        refuses("longer") { Release.read(signed + '\n'.code.toByte(), pin) }
        refuses("shorter") { Release.read(signed.copyOf(signed.size - 1), pin) }
    }

    @Test
    fun refusesKeysOfAnother() {
        val other = File(vectors, "other-keys.txt").takeIf(File::exists)?.readBytes()
        if (other != null) {
            refuses("other keys") { Release.read(other, pin) }
        }
        refuses("another pin") { Release.read(signed, "0".repeat(64)) }
    }

    @Test
    fun refusesAnotherFile() {
        val release = Release.read(signed, pin)
        val changed = file.copyOf().also { it[7] = 0 }
        for (given in listOf(changed, file + 0, file.copyOf(file.size - 1))) {
            refuses("${given.size} bytes") {
                copyChecked(release, given.inputStream(), ByteArrayOutputStream())
            }
        }
    }
}
