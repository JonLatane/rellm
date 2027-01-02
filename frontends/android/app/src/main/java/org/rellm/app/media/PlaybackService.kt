package org.rellm.app.media

import android.content.Intent
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.Player
import androidx.media3.datasource.DefaultDataSource
import androidx.media3.datasource.okhttp.OkHttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.session.MediaSession
import androidx.media3.session.MediaSessionService

/** Plays audio in the background with a media notification and lock-screen controls; the mini player and Audio page control it. */
class PlaybackService : MediaSessionService() {
    private var session: MediaSession? = null

    override fun onCreate() {
        super.onCreate()
        // The app's guarded client: a media URL from someone's post never reaches the reader's own network (PrivateAddressGuard).
        val http = OkHttpDataSource.Factory((application as? org.rellm.app.RellmApplication)?.model?.video?.client ?: org.rellm.core.OkHttpTransport.defaultClient)
        val player = ExoPlayer.Builder(this)
            .setMediaSourceFactory(DefaultMediaSourceFactory(DefaultDataSource.Factory(this, http)))
            .setAudioAttributes(AudioAttributes.Builder().setContentType(C.AUDIO_CONTENT_TYPE_MUSIC).setUsage(C.USAGE_MEDIA).build(), true)
            .setHandleAudioBecomingNoisy(true)
            .build()
        session = MediaSession.Builder(this, player).setCallback(ControllerGate(packageName)).build()
    }

    /**
     * The service has to be exported for the system's media surfaces (notification, lock screen, Bluetooth), so who may connect is decided here:
     * this app's own controller may do everything; another controller only if the system trusts it, and then with transport controls alone -- it
     * can't replace the queue or hand the player a media address of its own. Anything else is turned away.
     */
    private class ControllerGate(private val ownPackage: String) : MediaSession.Callback {
        override fun onConnect(session: MediaSession, controller: MediaSession.ControllerInfo): MediaSession.ConnectionResult = when {
            // By uid, which the system vouches for (a package name a controller supplies may be any app's): only this app's own process.
            controller.uid == android.os.Process.myUid() && controller.packageName == ownPackage -> MediaSession.ConnectionResult.AcceptedResultBuilder(session).build()
            controller.isTrusted -> MediaSession.ConnectionResult.AcceptedResultBuilder(session)
                .setAvailablePlayerCommands(
                    MediaSession.ConnectionResult.DEFAULT_PLAYER_COMMANDS.buildUpon()
                        .removeAll(
                            Player.COMMAND_SET_MEDIA_ITEM, Player.COMMAND_CHANGE_MEDIA_ITEMS, Player.COMMAND_PREPARE, Player.COMMAND_RELEASE,
                            Player.COMMAND_SET_PLAYLIST_METADATA, Player.COMMAND_SET_AUDIO_ATTRIBUTES, Player.COMMAND_SET_DEVICE_VOLUME_WITH_FLAGS,
                        ).build(),
                )
                .build()
            else -> MediaSession.ConnectionResult.reject()
        }
    }

    override fun onGetSession(controllerInfo: MediaSession.ControllerInfo): MediaSession? = session

    /** Swiping the app away stops playback that isn't going (so the service doesn't linger), and keeps what is playing. */
    override fun onTaskRemoved(rootIntent: Intent?) {
        val player = session?.player
        if (player == null || !player.playWhenReady || player.mediaItemCount == 0 || player.playbackState == Player.STATE_ENDED) stopSelf()
    }

    override fun onDestroy() {
        session?.run { player.release(); release() }
        session = null
        super.onDestroy()
    }
}
