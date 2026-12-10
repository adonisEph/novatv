package com.novatv.novatv

import android.content.Intent
import android.graphics.Color
import android.os.Bundle
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.view.ViewGroup.LayoutParams.WRAP_CONTENT
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import androidx.activity.ComponentActivity
import java.io.File

/// Activité 100% native (aucune dépendance au moteur Flutter).
/// Écran de diagnostic UNIQUE qui combine tout ce qu'on sait du dernier
/// lancement : rapport de crash natif (signal + pile d'appels résolue en
/// bibliothèques) et trace de démarrage jalonnée. Une seule photo suffit.
class CrashReportActivity : ComponentActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Installe la capture pour CE processus aussi tôt que possible.
        try {
            val target = File(filesDir, "leo-crash.txt")
            CrashHandler.install(target.absolutePath)
        } catch (_: Throwable) {
        }

        val crashFile = File(filesDir, "leo-crash.txt")
        val crashRaw = try {
            if (crashFile.exists()) crashFile.readText() else ""
        } catch (_: Throwable) {
            ""
        }
        val hasCrash = crashRaw.contains("signal:")

        val bootFile = BootTracer.bootFile(filesDir)
        val previousBoot = try {
            if (bootFile.exists()) bootFile.readText() else ""
        } catch (_: Throwable) {
            ""
        }
        // Nouvelle trace pour CE démarrage (réinitialise le fichier).
        BootTracer.init(filesDir)
        BootTracer.mark("CrashReportActivity.onCreate")

        val bootIncomplete = previousBoot.isNotEmpty() &&
            !previousBoot.contains("premiere frame Flutter affichee")

        if (hasCrash || bootIncomplete) {
            showDiag(
                crashRaw = if (hasCrash) crashRaw else null,
                bootTrace = previousBoot,
                crashFile = crashFile
            )
        } else {
            openApp()
        }
    }

    private fun showDiag(crashRaw: String?, bootTrace: String, crashFile: File) {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.rgb(13, 17, 23))
            setPadding(48, 40, 48, 40)
        }

        val title = TextView(this).apply {
            text = "Léo IPTV — diagnostic"
            setTextColor(Color.WHITE)
            textSize = 24f
        }
        root.addView(title, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        val sysinfo = TextView(this).apply {
            text = "${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL} — " +
                "android ${android.os.Build.VERSION.RELEASE} (sdk ${android.os.Build.VERSION.SDK_INT}) — " +
                android.os.Build.SUPPORTED_ABIS.joinToString(",")
            setTextColor(Color.rgb(139, 148, 158))
            textSize = 13f
            setPadding(0, 10, 0, 0)
        }
        root.addView(sysinfo, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        val report = StringBuilder()
        if (crashRaw != null) {
            report.append("■ CRASH CAPTURÉ\n")
            report.append(extractSummary(crashRaw))
            report.append("\n")
        }
        if (bootTrace.isNotEmpty()) {
            report.append("■ TRACE DU DÉMARRAGE\n")
            report.append(condenseBoot(bootTrace))
        }
        if (report.isEmpty()) report.append("(rien à signaler)")

        val body = TextView(this).apply {
            text = report.toString()
            setTextColor(Color.rgb(255, 200, 87))
            textSize = 15f
            typeface = android.graphics.Typeface.MONOSPACE
            setPadding(0, 20, 0, 20)
        }
        val scroll = ScrollView(this).apply { addView(body) }
        root.addView(scroll, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))

        val hint = TextView(this).apply {
            text = "Photographiez cet écran ENTIER et envoyez la photo (faites défiler si besoin, plusieurs photos)."
            setTextColor(Color.rgb(139, 148, 158))
            textSize = 14f
        }
        root.addView(hint, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        val button = Button(this).apply {
            text = "Ouvrir Léo IPTV"
            setOnClickListener {
                try {
                    crashFile.renameTo(File(filesDir, "leo-crash.txt.vu"))
                } catch (_: Throwable) {
                }
                openApp()
            }
        }
        val btnParams = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)
        btnParams.topMargin = 16
        root.addView(button, btnParams)

        setContentView(root)
    }

    private fun openApp() {
        BootTracer.mark("forward vers MainActivity")
        startActivity(Intent(this, MainActivity::class.java))
        finish()
    }

    /// Condense la trace : les heartbeats (qui inondent) sont résumés en
    /// une ligne donnant la durée de vie du thread UI — l'info qui compte.
    private fun condenseBoot(trace: String): String {
        val out = StringBuilder()
        var hbCount = 0
        var lastHb = ""
        for (line in trace.split('\n')) {
            if (line.contains("heartbeat") || line.contains("watchdog")) {
                hbCount++
                lastHb = line.substringBefore(":").trim()
            } else if (line.isNotBlank()) {
                out.append(line).append('\n')
            }
        }
        if (hbCount > 0) {
            out.append("→ activité jusqu'à ").append(lastHb)
                .append(" (").append(hbCount).append(" heartbeats)\n")
        } else {
            out.append("→ AUCUN heartbeat : thread UI figé ou mort\n")
        }
        return out.toString().take(2200)
    }

    /// Résumé du crash : signal/pc + bibliothèque fautive + pile d'appels
    /// résolue en noms de bibliothèques (l'info décisive).
    private fun extractSummary(raw: String): String {
        val out = StringBuilder()
        val sig = Regex("""signal: (\d+)""").find(raw)?.groupValues?.get(1)
        val pc = Regex("""pc: (0x[0-9a-f]+)""").find(raw)?.groupValues?.get(1)
        val addr = Regex("""fault_addr: (0x[0-9a-f]+)""").find(raw)?.groupValues?.get(1)
        if (sig != null) out.append("signal : ").append(sig)
            .append(if (sig == "6") " (abandon volontaire)" else "").append('\n')
        if (addr != null) out.append("adresse fautive : ").append(addr).append('\n')

        // Charge toutes les lignes maps pour la résolution d'adresses.
        val maps = mutableListOf<Triple<Long, Long, String>>()
        for (line in raw.split('\n')) {
            val m = Regex("""^([0-9a-f]+)-([0-9a-f]+) (\S+) (\S+) (\S+) (\S+) ?(.*)$""")
                .find(line) ?: continue
            val start = m.groupValues[1].toLongOrNull(16) ?: continue
            val end = m.groupValues[2].toLongOrNull(16) ?: continue
            val path = m.groupValues[7].trim().ifEmpty { "[anon]" }
            maps.add(Triple(start, end, path))
        }
        fun resolve(hexAddr: String): String {
            val v = hexAddr.removePrefix("0x").toLongOrNull(16) ?: return "?"
            for ((s, e, p) in maps) {
                if (v in s until e) {
                    val base = p.substringAfterLast('/')
                    return "$hexAddr $base"
                }
            }
            return "$hexAddr ??"
        }

        if (pc != null) out.append("pc : ").append(resolve(pc)).append('\n')

        // Pile d'appels capturée par le handler (bt: 0x...)
        val frames = Regex("""bt: (0x[0-9a-f]+)""").findAll(raw)
            .map { it.groupValues[1] }.toList()
        if (frames.isNotEmpty()) {
            out.append("\nPILE D'APPEL (qui appelle quoi) :\n")
            var lastLib = ""
            var shown = 0
            for (f in frames) {
                if (shown >= 14) break
                val r = resolve(f)
                val lib = r.substringAfter(' ')
                if (lib == lastLib) continue  // déduplique les cadres d'une même lib
                lastLib = lib
                out.append("  ").append(r).append('\n')
                shown++
            }
        }
        if (out.isEmpty()) out.append("(rapport illisible)\n").append(raw.take(500))
        return out.toString()
    }
}
