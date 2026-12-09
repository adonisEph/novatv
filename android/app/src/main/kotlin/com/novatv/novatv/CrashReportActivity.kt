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
            val raw = try {
                crashFile.readText()
            } catch (_: Throwable) {
                ""
            }
            // Rapport lisible (signal+pc extraits) → l'afficher tel quel.
            // Sinon le crash natif n'a rien écrit d'exploitable : la trace
            // de démarrage est bien plus parlante — tomber dans la branche
            // boot ci-dessous plutôt que montrer « (rapport illisible) ».
            if (raw.contains("signal:")) {
                showReport(crashFile)
                return
            }
        }

        // Trace de démarrage du boot PRÉCÉDENT : si la première frame
        // Flutter n'y figure pas, l'app n'a jamais réussi à s'afficher —
        // c'est exactement le cas qu'on veut diagnostiquer. On affiche la
        // trace AVANT de relancer, pour que l'utilisateur la photographie.
        val bootFile = BootTracer.bootFile(filesDir)
        val previousBoot = try {
            if (bootFile.exists()) bootFile.readText() else ""
        } catch (_: Throwable) {
            ""
        }
        // Nouvelle trace pour CE démarrage (réinitialise le fichier).
        BootTracer.init(filesDir)
        BootTracer.mark("CrashReportActivity.onCreate")

        if (previousBoot.isNotEmpty() &&
            !previousBoot.contains("premiere frame Flutter affichee")
        ) {
            showBootTrace(previousBoot)
        } else {
            openApp()
        }
    }

    private fun showBootTrace(trace: String) {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.rgb(13, 17, 23))
            setPadding(48, 48, 48, 48)
        }

        val title = TextView(this).apply {
            text = "Léo IPTV — diagnostic de démarrage"
            setTextColor(Color.WHITE)
            textSize = 24f
        }
        root.addView(title, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        val sysinfo = TextView(this).apply {
            text = "appareil: ${android.os.Build.MANUFACTURER} ${android.os.Build.MODEL} — " +
                "android ${android.os.Build.VERSION.RELEASE} (sdk ${android.os.Build.VERSION.SDK_INT}) — " +
                android.os.Build.SUPPORTED_ABIS.joinToString(",")
            setTextColor(Color.rgb(139, 148, 158))
            textSize = 13f
            setPadding(0, 16, 0, 0)
        }
        root.addView(sysinfo, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        val body = TextView(this).apply {
            text = "Trace du dernier démarrage (la première frame n'apparaît pas — c'est là que ça coince) :\n\n" +
                trace.take(4000)
            setTextColor(Color.rgb(255, 200, 87))
            textSize = 15f
            setPadding(0, 24, 0, 24)
        }
        val scroll = ScrollView(this).apply { addView(body) }
        root.addView(scroll, LinearLayout.LayoutParams(MATCH_PARENT, 0, 1f))

        val hint = TextView(this).apply {
            text = "Photographiez cet écran et envoyez la photo — elle dit exactement où le démarrage s'arrête."
            setTextColor(Color.rgb(139, 148, 158))
            textSize = 14f
        }
        root.addView(hint, LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT))

        val button = Button(this).apply {
            text = "Réessayer le lancement"
            setOnClickListener { openApp() }
        }
        val btnParams = LinearLayout.LayoutParams(MATCH_PARENT, WRAP_CONTENT)
        btnParams.topMargin = 24
        root.addView(button, btnParams)

        setContentView(root)
    }

    private fun openApp() {
        BootTracer.mark("forward vers MainActivity")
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
