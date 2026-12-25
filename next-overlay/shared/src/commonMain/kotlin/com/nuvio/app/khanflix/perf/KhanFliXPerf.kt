package com.nuvio.app.khanflix.perf

import co.touchlab.kermit.Logger
import co.touchlab.kermit.Severity

// KhanFliX NeXt: speed settings for the shared Kotlin code.
object KhanFliXPerf {
    /**
     * Release builds format and write every debug and info line the shared code logs (about 270
     * call sites, some in Home, stream and search paths) although nobody reads them on an Apple
     * TV. Warnings and errors still go out. Called once at launch from Swift (KhanFliXSpeed).
     */
    fun quietLogs() {
        Logger.setMinSeverity(Severity.Warn)
    }
}
