package tr.com.lifeos.atolye

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import org.tukaani.xz.XZInputStream
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.nio.file.Files

/** Arşiv sistemin `tar`ıyla yapılır, bizim açıcıyla açılır ve `diff` ile karşılaştırılır. */
class TarTest {
    @get:Rule val g = TemporaryFolder()

    private fun sh(betik: String): String {
        val p = ProcessBuilder("bash", "-ec", betik).directory(g.root).redirectErrorStream(true).start()
        val c = p.inputStream.bufferedReader().readText()
        assertEquals(c, 0, p.waitFor())
        return c
    }

    private fun dene(bicim: String) {
        sh("""
            mkdir -p kaynak/arch/{bin,bos,gizli} && cd kaynak/arch
            echo merhaba > bin/a; chmod 755 bin/a; ln bin/a bin/sabit; ln -s a bin/bag; ln -s /etc/yok mutlak
            head -c 700000 /dev/urandom > buyuk; touch -d '2025-09-27 20:00:00.5' buyuk; : > sifir; echo x > "türkçe ad"
            u=$(printf 'u%.0s' {1..120}); mkdir -p "${'$'}u/${'$'}u"; echo uzun > "${'$'}u/${'$'}u/dosya"; ln -s "${'$'}u/${'$'}u/dosya" uzunbag
            echo s > gizli/shadow; chmod 400 gizli/shadow; chmod 555 bos
            cd .. && tar --format=$bicim -cJf ../a.tar.xz arch
        """)
        val cikti = File(g.root, "cikti")
        val n = File(g.root, "a.tar.xz").inputStream().use { XZInputStream(it).use { x -> Tar.ac(x, cikti) } }
        sh("diff -r --no-dereference kaynak/arch cikti")
        val tarihler = "find . -mindepth 1 ! -type l -printf '%P %Ts %m\\n' | sort"
        // Açıcı, sahibine yazma iznini bilerek ekler; gerisi ve bütün tarihler aynı kalmalı
        sh("chmod -R u+rwX kaynak/arch; diff <(cd kaynak/arch; $tarihler) <(cd cikti; $tarihler)")
        assertEquals(7, n) // a, sabit, buyuk, sifir, türkçe ad, dosya, shadow
    }

    @Test fun gnu() = dene("gnu")
    @Test fun pax() = dene("pax")

    @Test fun izinlerVeBaglar() {
        sh("mkdir -p k/arch/d; echo a > k/arch/d/calis; chmod 751 k/arch/d/calis; ln -s calis k/arch/d/bag; tar -C k -cf a.tar arch")
        val cikti = File(g.root, "c")
        File(g.root, "a.tar").inputStream().use { Tar.ac(it, cikti) }
        assertEquals("751", sh("stat -c %a c/d/calis").trim())
        assertEquals("calis", Files.readSymbolicLink(File(cikti, "d/bag").toPath()).toString())
    }

    /** 0000 kipli dosya ve klasör (ör. /etc/shadow): uygulama yine de okuyup yazabilmeli. */
    @Test fun izinsizler() {
        sh("mkdir -p k/arch/d; echo a > k/arch/d/f; tar -C k --mode=0 -cf a.tar arch")
        File(g.root, "a.tar").inputStream().use { Tar.ac(it, File(g.root, "c")) }
        assertEquals("700 600", sh("echo $(stat -c %a c/d c/d/f)").trim())
    }

    @Test fun disariCikamaz() {
        sh("mkdir -p k/arch; echo kotu > kotu; cd k; tar -P --transform='s,^.*kotu,arch/../../kacti,' -cf ../a.tar ../kotu")
        try {
            File(g.root, "a.tar").inputStream().use { Tar.ac(it, File(g.root, "c")) }
            fail("reddedilmeliydi")
        } catch (_: IOException) {
        }
        assertTrue(!File(g.root, "kacti").exists())
    }

    @Test fun yarimArsiv() {
        sh("mkdir -p k/arch; head -c 90000 /dev/urandom > k/arch/b; tar -C k -cf a.tar arch")
        val yarim = File(g.root, "a.tar").readBytes().copyOf(50_000)
        try {
            Tar.ac(ByteArrayInputStream(yarim), File(g.root, "c"))
            fail("yarım arşiv kabul edildi")
        } catch (_: IOException) {
        }
    }

    /** ARSIV=/yol/arch.tar.xz verilirse gerçek arşiv sistemin tar'ıyla aynı mı açılıyor, bakılır. */
    @Test fun gercekArsiv() {
        val a = System.getenv("ARSIV") ?: return
        val cikti = File(g.root, "c")
        File(a).inputStream().buffered().use { XZInputStream(it).use { x -> Tar.ac(x, cikti) } }
        sh("mkdir s; tar -xJf '$a' -C s --strip-components=1 --no-same-owner --mode=u+rwX 2>/dev/null || true; chmod -R u+rwX s; diff -rq --no-dereference s c")
    }
}
