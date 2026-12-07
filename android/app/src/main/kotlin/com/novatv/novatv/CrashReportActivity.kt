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
/// Si un crash précédent a été capturé, affiche le rapport AVANT de
/// laisser l'utilisateur ouvrir l'application — indispensable sur les
/// appareils où le moteur graphique meurt avant la première frame.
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
        if (crashFile.exists()) {
            showReport(crashFile)
        } else {
            openApp()
        }
    }

    private fun openApp() {
        startActivity(Intent(this, MainActivity::class.java))
        finish()
    }

    private fun showReport(crashFile: File) {
        val raw = try {
            crashFile.readText()
        } catch (_: Throwable) {
            ""
        }
        val summary = extractSummary(raw)

        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.rgb(13, 17, 23))
            setPadding(48, 48, 48, 48)
        }

        val title = TextView(this).apply {
            text = "Léo IPTV — rapport de crash"
            setTextColor(Color.WHITE)
            textSize = 24f
        }
        root.addView(title, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        val body = TextView(this).apply {
            text = summary
            setTextColor(Color.rgb(255, 107, 107))
            textSize = 16f
            setPadding(0, 32, 0, 32)
        }
        val scroll = ScrollView(this).apply { addView(body) }
        root.addView(scroll, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))

        val hint = TextView(this).apply {
            text = "Photographiez cet écran et envoyez la photo."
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
        btnParams.topMargin = 24
        root.addView(button, btnParams)

        setContentView(root)
    }

    private fun extractSummary(raw: String): String {
        val out = StringBuilder()
        val sig = Regex("signal: (\\d+)").find(raw)?.groupValues?.get(1)
        val pc = Regex("pc: (0x[0-9a-f]+)").find(raw)?.groupValues?.get(1)
        val addr = Regex("fault_addr: (0x[0-9a-f]+)").find(raw)?.groupValues?.get(1)
        if (sig != null) out.append("signal : ").append(sig).append('\n')
        if (addr != null) out.append("adresse fautive : ").append(addr).append('\n')
        if (pc != null) {
            out.append("pc : ").append(pc).append('\n')
            val pcVal = pc.removePrefix("0x").toLongOrNull(16) ?: 0L
            for (line in raw.split('\n')) {
                val m = Regex("^([0-9a-f]+)-([0-9a-f]+) ").find(line) ?: continue
                val start = m.groupValues[1].toLongOrNull(16) ?: continue
                val end = m.groupValues[2].toLongOrNull(16) ?: continue
                if (pcVal in start until end) {
                    out.append('\n').append("COUPABLE :\n").append(line.trim()).append('\n')
                    break
                }
            }
        }
        if (out.isEmpty()) out.append("(rapport illisible)\n\n").append(raw.take(600))
        return out.toString()
    }
}
