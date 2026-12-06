package com.novatv.novatv

object CrashHandler {
    init {
        System.loadLibrary("leocrash")
    }

    @JvmStatic
    external fun install(path: String)
}
