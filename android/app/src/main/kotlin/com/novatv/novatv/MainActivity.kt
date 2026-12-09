package com.novatv.novatv

import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import java.io.File

class MainActivity : FlutterActivity() {

    private val heartbeatHandler = Handler(Looper.getMainLooper())
    private var heartbeatCount = 0
    private val heartbeat = object : Runnable {
        override fun run() {
            heartbeatCount++
            // Battement émis DEPUIS le thread principal : si l'UI se fige,
            // la trace s'arrête net — c'est la signature d'un hang, pas
            // d'un problème graphique.
            BootTracer.mark("heartbeat x$heartbeatCount (thread UI vivant)")
            heartbeatHandler.postDelayed(this, 2000)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        BootTracer.mark("MainActivity.onCreate debut")
        try {
            val target = File(filesDir, "leo-crash.txt")
            CrashHandler.install(target.absolutePath)
            BootTracer.mark("crash handler installe")
        } catch (t: Throwable) {
            BootTracer.mark("crash handler en echec: ${t.javaClass.simpleName}")
        }
        super.onCreate(savedInstanceState)
        BootTracer.mark("MainActivity.onCreate fin (moteur Flutter attache)")
        heartbeatHandler.postDelayed(heartbeat, 2000)
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        // LE jalon décisif : si cette ligne existe dans la trace, le moteur
        // a produit une frame — un écran blanc malgré elle serait un
        // problème de composition/surface, pas de rendu.
        BootTracer.mark("premiere frame Flutter affichee")
    }

    override fun onResume() {
        super.onResume()
        BootTracer.mark("MainActivity.onResume")
    }

    override fun onDestroy() {
        BootTracer.mark("MainActivity detruit")
        heartbeatHandler.removeCallbacks(heartbeat)
        super.onDestroy()
    }
}
