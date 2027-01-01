package org.rellm.app

import android.app.Activity
import android.app.Application
import android.os.Bundle
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.svg.SvgDecoder
import okio.Path.Companion.toOkioPath

open class RellmApplication : Application(), SingletonImageLoader.Factory {
    lateinit var model: AppModel
        private set

    /** Whether an activity of the app is on screen: a push is shown only when it isn't (the open app already has the message). */
    @Volatile var isInForeground = false
        private set
    private var started = 0

    protected open fun makeModel() = AppModel(this)

    override fun onCreate() {
        super.onCreate()
        model = makeModel()
        registerActivityLifecycleCallbacks(object : ActivityLifecycleCallbacks {
            override fun onActivityStarted(activity: Activity) { started++; isInForeground = true }
            override fun onActivityStopped(activity: Activity) { started = (started - 1).coerceAtLeast(0); isInForeground = started > 0 }
            override fun onActivityCreated(activity: Activity, savedInstanceState: Bundle?) {}
            override fun onActivityResumed(activity: Activity) {}
            override fun onActivityPaused(activity: Activity) {}
            override fun onActivitySaveInstanceState(activity: Activity, outState: Bundle) {}
            override fun onActivityDestroyed(activity: Activity) {}
        })
    }

    /** One image loader for the whole app: SVG (shield badges, small logos) as well as raster, with a disk cache. */
    override fun newImageLoader(context: PlatformContext): ImageLoader =
        ImageLoader.Builder(context)
            .components {
                // Through the app's guarded client: an image URL in someone's post can't make the app fetch from the reader's own network
                // (PrivateAddressGuard), nor be redirected there.
                add(OkHttpNetworkFetcherFactory(callFactory = { org.rellm.core.OkHttpTransport.defaultClient }))
                add(SvgDecoder.Factory())
            }
            .memoryCache { MemoryCache.Builder().maxSizePercent(context, 0.2).build() }
            .diskCache { DiskCache.Builder().directory(cacheDir.resolve("images").toOkioPath()).maxSizeBytes(128L * 1024 * 1024).build() }
            .build()
}
