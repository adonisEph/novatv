package com.novatv.novatv

import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import java.io.File

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Installe la capture de crash natif AVANT tout le reste :
        // si le moteur meurt, la cause exacte est écrite dans un fichier.
        try {
            val target = File(filesDir, "leo-crash.txt")
            CrashHandler.install(target.absolutePath)
        } catch (_: Throwable) {
        }
        super.onCreate(savedInstanceState)
    }
}
