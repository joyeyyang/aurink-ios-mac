package com.aurink.app

import android.app.Application
import com.aurink.core.util.AndroidPlatform

/** App entry: hands the context to the platform layer (files dir, settings). */
class AurinkApp : Application() {
    override fun onCreate() {
        super.onCreate()
        AndroidPlatform.appContext = this
    }
}
