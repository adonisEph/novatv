package com.novatv.novatv

import android.os.SystemClock
import java.io.File

/// Trace de démarrage autonome, pensée pour les appareils où l'écran
/// reste blanc sans aucun retour visuel (box TV bas de gamme). Chaque
/// jalon est horodaté et écrit dans files/leo-boot.txt ; au lancement
/// suivant, CrashReportActivity affiche la trace si le démarrage
/// précédent n'a pas atteint la première frame Flutter — c'est elle
/// qui distingue un blocage précoce d'un problème de rendu GPU.
object BootTracer {
    private var target: File? = null
    private var t0 = SystemClock.uptimeMillis()
    var firstFrameReached = false
        private set

    fun init(filesDir: File) {
        target = File(filesDir, "leo-boot.txt")
        try {
            target?.writeText("")
        } catch (_: Throwable) {
        }
        t0 = SystemClock.uptimeMillis()
        firstFrameReached = false
        mark("processus demarre")
    }

    fun mark(label: String) {
        if (label == "premiere frame Flutter affichee") firstFrameReached = true
        try {
            val dt = SystemClock.uptimeMillis() - t0
            target?.appendText("+${dt}ms: $label\n")
        } catch (_: Throwable) {
        }
    }

    fun bootFile(filesDir: File): File = File(filesDir, "leo-boot.txt")
}
