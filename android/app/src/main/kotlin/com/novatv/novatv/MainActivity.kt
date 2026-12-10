package com.novatv.novatv

import android.os.Bundle
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.loader.FlutterLoader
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

        // Chien de garde sur un thread SÉPARÉ : continue d'écrire même si le
        // thread UI est figé dans super.onCreate — discrimine gel définitif
        // et simple extrême lenteur de la box.
        Thread {
            var n = 0
            try {
                while (n < 150) {
                    Thread.sleep(2000)
                    n++
                    BootTracer.mark("watchdog ${n * 2}s ecoulees")
                }
            } catch (_: Throwable) {
            }
        }.apply { isDaemon = true }.start()

        try {
            val target = File(filesDir, "leo-crash.txt")
            CrashHandler.install(target.absolutePath)
            BootTracer.mark("crash handler installe")
        } catch (t: Throwable) {
            BootTracer.mark("crash handler en echec: ${t.javaClass.simpleName}")
        }

        // MICROSCOPE : décompose l'initialisation du moteur en étapes
        // mesurées. Ces appels sont idempotents et documentés — le moteur
        // les referait de toute façon dans super.onCreate, en silence.
        try {
            BootTracer.mark("loader startInitialization debut")
            val loader = FlutterLoader()
            loader.startInitialization(applicationContext)
            BootTracer.mark("loader startInitialization fin")
            BootTracer.mark("loader ensureInitializationComplete debut")
            loader.ensureInitializationComplete(applicationContext, null)
            BootTracer.mark("loader init COMPLET")
        } catch (t: Throwable) {
            BootTracer.mark("loader erreur: ${t.javaClass.simpleName}: ${t.message}")
        }

        super.onCreate(savedInstanceState)
        BootTracer.mark("MainActivity.onCreate fin (moteur Flutter attache)")
        heartbeatHandler.postDelayed(heartbeat, 2000)
    }

    override fun provideFlutterEngine(context: android.content.Context): FlutterEngine {
        // Création instrumentée du moteur : si le gel est ICI, la trace
        // s'arrêtera entre « debut » et « fin » — sinon il est ailleurs
        // (attachement à l'activité, enregistrement des plugins…).
        BootTracer.mark("creation FlutterEngine debut")
        val engine = try {
            FlutterEngine(context)
        } catch (t: Throwable) {
            BootTracer.mark("creation FlutterEngine ERREUR: ${t.javaClass.simpleName}: ${t.message}")
            throw t
        }
        BootTracer.mark("creation FlutterEngine fin")
        return engine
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
