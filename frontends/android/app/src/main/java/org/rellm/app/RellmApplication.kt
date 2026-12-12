package org.rellm.app

import android.app.Application
import coil3.ImageLoader
import coil3.PlatformContext
import coil3.SingletonImageLoader
import coil3.disk.DiskCache
import coil3.memory.MemoryCache
import coil3.network.okhttp.OkHttpNetworkFetcherFactory
import coil3.svg.SvgDecoder
import okio.Path.Companion.toOkioPath

class RellmApplication : Application(), SingletonImageLoader.Factory {
    lateinit var model: AppModel
        private set

    override fun onCreate() {
        super.onCreate()
        model = AppModel(this)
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
