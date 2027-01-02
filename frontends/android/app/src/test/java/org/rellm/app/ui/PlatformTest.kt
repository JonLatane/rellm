package org.rellm.app.ui

import android.app.Notification
import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.view.KeyEvent
import android.webkit.WebView
import androidx.lifecycle.Lifecycle
import androidx.compose.ui.test.hasClickAction
import androidx.compose.ui.test.hasText
import com.google.firebase.messaging.RemoteMessage
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.rellm.app.FakeServer
import org.rellm.app.MainActivity
import org.rellm.app.UploadServer
import org.rellm.app.push.PushNotifier
import org.rellm.app.push.RellmMessagingService
import org.rellm.core.accounts.PushPayload
import org.rellm.core.content.SocialEmbed
import org.rellm.core.feed.MediaAdapter
import org.robolectric.Robolectric
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf

/** Where the app meets Android: notifications, what other apps hand it, keyboard shortcuts, sharing files, embedded frames. */
class PlatformTest : PageTest() {
    private val context: Context get() = RuntimeEnvironment.getApplication()
    private val notifications get() = shadowOf(context.getSystemService(NotificationManager::class.java)).allNotifications

    private fun allow() = shadowOf(RuntimeEnvironment.getApplication()).grantPermissions(android.Manifest.permission.POST_NOTIFICATIONS)

    private fun tapped(notification: Notification): Intent = shadowOf(notification.contentIntent).savedIntent

    @Test fun aPushIsShownAndTappingItOpensItsLink() {
        allow()
        PushNotifier.show(context, PushPayload("Frankie", "Are you coming?", "https://${FakeServer.HOST}/post/post"))
        val shown = notifications.single()
        assertEquals("Frankie", shown.extras.getString(Notification.EXTRA_TITLE))
        assertEquals("Are you coming?", shown.extras.getString(Notification.EXTRA_TEXT))
        assertEquals("New message", shown.publicVersion.extras.getString(Notification.EXTRA_TEXT))
        assertEquals("https://${FakeServer.HOST}/post/post", tapped(shown).dataString)
        assertTrue(tapped(shown).getBooleanExtra(PushNotifier.EXTRA_NOTIFICATION, false))
    }

    @Test fun aPushWithoutALinkOpensMessages() {
        allow()
        PushNotifier.show(context, PushPayload("", "Hello", null))
        PushNotifier.show(context, PushPayload("Elsewhere", "Hi", "https://elsewhere.example/messages?x=1"))
        assertEquals(listOf("https://${FakeServer.HOST}/messages"), notifications.map { tapped(it).dataString }.distinct())
    }

    @Test fun onlyTheMessagesPageIsTakenToTheAppsOwnServer() {
        assertEquals("https://own.example/messages", PushNotifier.messagesPage("https://other.example/messages/?a=b#c", "own.example"))
        assertNull(PushNotifier.messagesPage("http://other.example/messages", "own.example"))
        assertNull(PushNotifier.messagesPage("https://other.example/post/1", "own.example"))
        assertNull(PushNotifier.messagesPage("not a link", "own.example"))
    }

    private fun push(vararg data: Pair<String, String>) {
        val service = Robolectric.buildService(RellmMessagingService::class.java).create().get()
        service.onMessageReceived(RemoteMessage.Builder("push@test").setData(mapOf(*data)).build())
        service.onNewToken("new token")
    }

    @Test fun aPushIsNotShownWhileTheAppIsOpenOrSwitchedOff() {
        allow()
        app
        push("title" to "Open", "body" to "app")
        assertTrue(notifications.isEmpty())
        app.activityRule.scenario.moveToState(Lifecycle.State.CREATED)
        model.prefs.choosePushEnabled(false)
        push("title" to "Off", "body" to "app")
        assertTrue(notifications.isEmpty())
        model.prefs.choosePushEnabled(true)
        push("other" to "nothing to show")
        assertTrue(notifications.isEmpty())
        push("title" to "Now", "body" to "shown")
        assertEquals("Now", notifications.single().extras.getString(Notification.EXTRA_TITLE))
    }

    private fun hand(intent: Intent) {
        val method = MainActivity::class.java.getDeclaredMethod("onNewIntent", Intent::class.java).apply { isAccessible = true }
        app.runOnUiThread { method.invoke(app.activity, intent) }
        app.waitForIdle()
    }

    @Test fun textSharedToTheAppStartsAPost() {
        find(androidx.compose.ui.test.hasTestTag("tab-home"))
        hand(Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, "From another app"))
        see("From another app")
    }

    @Test fun aLinkHandedToTheAppIsOpened() {
        find(androidx.compose.ui.test.hasTestTag("tab-home"))
        hand(Intent(Intent.ACTION_VIEW, Uri.parse("https://${FakeServer.HOST}/post/post")))
        see("Nice one!")
        // Nothing to do for an empty share or a view of nothing.
        hand(Intent(Intent.ACTION_VIEW))
        hand(Intent(Intent.ACTION_SEND_MULTIPLE).setType("image/*"))
        see("Nice one!")
    }

    @Test fun aTappedNotificationOpensItsConversation() {
        find(androidx.compose.ui.test.hasTestTag("tab-home"))
        hand(Intent(Intent.ACTION_VIEW, Uri.parse("https://${FakeServer.HOST}/messages?messaging_group=group")).putExtra(PushNotifier.EXTRA_NOTIFICATION, true))
        see("Are you coming tonight?")
        find(hasText("Message") and androidx.compose.ui.test.hasSetTextAction())
    }

    @Test fun aMastodonReturnThatWasNotAskedForSaysSo() {
        find(androidx.compose.ui.test.hasTestTag("tab-home"))
        hand(Intent(Intent.ACTION_VIEW, Uri.parse("${context.packageName}:/oauth/mastodon?code=x&state=y")))
        see("That sign-in had expired. Start connecting again.")
    }

    @Test fun keyboardShortcutsChangeTabs() {
        find(androidx.compose.ui.test.hasTestTag("tab-home"))
        fun press(code: Int, ctrl: Boolean = true) {
            val event = KeyEvent(0, 0, KeyEvent.ACTION_DOWN, code, 0, if (ctrl) KeyEvent.META_CTRL_ON or KeyEvent.META_CTRL_LEFT_ON else 0)
            app.runOnUiThread { app.activity.onKeyShortcut(code, event) }
            app.waitForIdle()
        }
        press(KeyEvent.KEYCODE_3)
        see("Search posts")
        assertFalse(app.activity.onKeyShortcut(KeyEvent.KEYCODE_2, KeyEvent(0, 0, KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_2, 0, 0)))
    }

    @Test fun aFileIsFetchedAndShared() {
        val web = UploadServer().apply { answer = { 200 to "the bytes" } }
        app
        model.fileClient = web.client
        val item = MediaAdapter(org.rellm.core.ServerEndpoint(FakeServer.HOST)!!).item(FakeServer.media[0])
        val uri = runBlocking { MediaShare.export(context, model, item) }!!
        assertEquals("the bytes", context.contentResolver.openInputStream(uri)!!.bufferedReader().readText())
        assertTrue(uri.toString(), uri.toString().contains("Stage%20picture"))
        app.runOnUiThread { MediaShare.share(app.activity, uri, "image/png") }
        val chooser = shadowOf(app.activity).nextStartedActivity
        assertEquals(Intent.ACTION_CHOOSER, chooser.action)
        web.answer = { 403 to "no" }
        assertNull(runBlocking { MediaShare.export(context, model, item) })
    }

    private fun webView(view: android.view.View): WebView? = view as? WebView
        ?: (view as? android.view.ViewGroup)?.let { group -> (0 until group.childCount).firstNotNullOfOrNull { webView(group.getChildAt(it)) } }

    @Test fun anotherNetworksPostIsShownInItsFrame() {
        val embed = SocialEmbed.from("https://x.com/someone/status/12345")!!
        show { SocialEmbedView(embed) }
        var web: WebView? = null
        waitFor("the frame") { app.waitForIdle(); web = webView(app.activity.window.decorView); web != null }
        val shadow = shadowOf(web!!)
        val page = shadow.lastLoadDataWithBaseURL.data
        assertTrue(page, page.contains("sandbox=") && page.contains(embed.src.replace("&", "&amp;")))
        tap(hasText(embed.linkText, substring = true) and hasClickAction())
        assertEquals("https://x.com/someone/status/12345", pageNav.externalLink)
        // A link the frame opens goes to the browser, not into the frame.
        val request = object : android.webkit.WebResourceRequest {
            override fun getUrl() = Uri.parse("https://x.com/elsewhere")
            override fun isForMainFrame() = true
            override fun isRedirect() = false
            override fun hasGesture() = true
            override fun getMethod() = "GET"
            override fun getRequestHeaders() = emptyMap<String, String>()
        }
        assertTrue(shadow.webViewClient.shouldOverrideUrlLoading(web!!, request))
        assertEquals("https://x.com/elsewhere", pageNav.externalLink)
        assertNotNull(shadow.getJavascriptInterface("RellmEmbed"))
    }
}
