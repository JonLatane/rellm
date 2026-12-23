package org.rellm.app.ui

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.Intent
import android.content.MutableContextWrapper
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Message
import android.os.Process
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Language
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalFocusManager
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LifecycleEventEffect
import org.rellm.app.Prefs
import org.rellm.core.browser.BrowserAddress
import org.rellm.core.browser.BrowserSession
import org.rellm.core.browser.BrowserTab

/** The browser's place in the row of pages, after the server's tabs. */
const val BROWSER_TAB_ID = "rellm.in-app-browser"

val browserTab = AppTab(BROWSER_TAB_ID, "Browser", null, null, Icons.Filled.Language)

/** What a tab's web view is doing. */
data class BrowserPageState(val canGoBack: Boolean = false, val canGoForward: Boolean = false, val progress: Int = 100, val error: String? = null)

/**
 * The in-app browser: the tabs and history ([BrowserSession], saved on the device) and a web view per tab, made when the tab is first
 * shown and kept while it is open. The iOS twin is `Native/Browser/BrowserModel.swift`.
 */
@Stable
class BrowserModel(private val prefs: Prefs) {
    var session by mutableStateOf(BrowserSession.decode(prefs.browserSession))
        private set
    val states = mutableStateMapOf<String, BrowserPageState>()
    private val webViews = HashMap<String, WebView>()

    /** Counts web views thrown away behind the page's back (their renderer died), so the page makes a new one. */
    var generation by mutableIntStateOf(0)
        private set

    /** Where addresses that aren't pages go (`mailto:`, `tel:`, downloads): out of the app. */
    var openExternally: (String) -> Unit = {}
    /** A download a page asked for, waiting for the reader to say whether it goes to their browser: a page can start one by itself. */
    var download by mutableStateOf<String?>(null)
    /** Per tab, the `http` addresses already asked for securely since the last page finished, so a server that sends them back can't loop. */
    private val upgraded = HashMap<String, MutableSet<String>>()
    /** The page's file picker, for `<input type="file">`. */
    var chooseFiles: ((Intent, ValueCallback<Array<Uri>>) -> Unit)? = null

    val selectedState: BrowserPageState get() = states[session.selectedId] ?: BrowserPageState()

    private fun save(next: BrowserSession) {
        if (next == session) return
        session = next
        prefs.browserSession = next.encoded()
    }

    /** Opens a link in a new tab (or the untouched empty one). */
    fun open(url: String) {
        val secure = secured(url)
        save(session.open(secure))
        webViews[session.selectedId]?.loadUrl(secure)
    }

    /** What was typed in the address field, in the selected tab. */
    fun load(input: String) {
        val url = BrowserAddress.url(input)?.let(::secured) ?: return
        val id = session.selectedId
        states[id] = selectedState.copy(error = null)
        val view = webViews[id]
        if (view != null) view.loadUrl(url)
        else save(session.copy(tabs = session.tabs.map { if (it.id == id) it.copy(url = url) else it }))
    }

    // (The app allows no cleartext traffic, so an http link is asked for securely rather than failing.)
    private fun secured(url: String): String = if (url.startsWith("http://", ignoreCase = true)) "https://" + url.substring(7) else url

    fun newTab() = save(session.open(null))
    fun select(id: String) = save(session.select(id))
    fun moveOnto(id: String, target: String) = save(session.moveOnto(id, target))
    fun moveBy(id: String, offset: Int) = save(session.moveBy(id, offset))

    fun close(id: String) {
        discard(id)
        save(session.close(id, prefs.keepsClosedTabHistory))
    }

    fun forgetClosedHistory() = save(session.forgetClosedHistory())
    fun clearHistory() = save(session.clearHistory())

    fun goBack() { webViews[session.selectedId]?.goBack() }
    fun goForward() { webViews[session.selectedId]?.goForward() }
    fun go(steps: Int) { webViews[session.selectedId]?.goBackOrForward(steps) }

    fun reload() {
        val id = session.selectedId
        states[id] = selectedState.copy(error = null)
        webViews[id]?.reload()
    }

    /** The pages behind (or ahead of) the current one, nearest first, with how many steps away each is. */
    fun backForward(forward: Boolean): List<Pair<Int, String>> {
        val list = webViews[session.selectedId]?.copyBackForwardList() ?: return emptyList()
        val indices = if (forward) (list.currentIndex + 1 until list.size) else (list.currentIndex - 1 downTo 0)
        return indices.take(15).map { i -> val item = list.getItemAtIndex(i); (i - list.currentIndex) to (item.title?.ifEmpty { null } ?: item.url) }
    }

    /** Stops the pages (video, sound, timers) while the browser isn't on screen. */
    fun pause() = webViews.values.forEach { it.onPause() }

    fun resume() { webViews[session.selectedId]?.onResume() }

    /** Throws away the web views (the browser was switched off); the tabs stay for next time. */
    fun unload() {
        webViews.keys.toList().forEach(::discard)
    }

    fun hasWebView(id: String): Boolean = webViews.containsKey(id)

    private fun discard(id: String) {
        webViews.remove(id)?.let { view -> (view.parent as? ViewGroup)?.removeView(view); view.destroy() }
        states.remove(id)
        upgraded.remove(id)
    }

    /** The tab's web view, made (and sent to the tab's page) if there isn't one. */
    fun webView(context: Context, tab: BrowserTab): WebView {
        webViews[tab.id]?.let { view ->
            (view.context as? MutableContextWrapper)?.baseContext = context
            (view.parent as? ViewGroup)?.removeView(view)
            return view
        }
        return make(context, tab.id).also { view -> tab.url?.let(view::loadUrl) }
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun make(context: Context, id: String): WebView {
        val view = WebView(MutableContextWrapper(context))
        view.layoutParams = ViewGroup.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        view.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            setSupportZoom(true)
            builtInZoomControls = true
            displayZoomControls = false
            useWideViewPort = true
            loadWithOverviewMode = true
            setSupportMultipleWindows(true)
        }
        view.webViewClient = client(id)
        view.webChromeClient = chrome(id)
        // (A question already on screen keeps its file: a second download mustn't change what "Open" opens.)
        view.setDownloadListener { url, _, _, _, _ -> if (download == null) download = url }
        webViews[id] = view
        return view
    }

    private fun record(id: String, view: WebView, url: String?, title: String) {
        if (webViews[id] !== view) return
        if (url != null) save(session.visit(id, url, title))
        states[id] = (states[id] ?: BrowserPageState()).copy(canGoBack = view.canGoBack(), canGoForward = view.canGoForward())
    }

    private fun client(id: String) = object : WebViewClient() {
        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            val url = request.url.toString()
            if (BrowserAddress.isWeb(url)) {
                // A tapped or redirected `http` page is asked for securely, as a typed one is (subresources and forms are left alone).
                if (request.isForMainFrame && request.method == "GET" && url.startsWith("http://", ignoreCase = true)) {
                    val again = !upgraded.getOrPut(id) { mutableSetOf() }.add(url)
                    if (again && request.isRedirect) return false
                    view.loadUrl(secured(url))
                    return true
                }
                return false
            }
            // Only what the reader tapped leaves the app, and only for these schemes: a page can't launch apps by itself.
            if (request.hasGesture() && request.url.scheme?.lowercase() in listOf("mailto", "tel", "sms", "geo")) openExternally(url)
            return true
        }

        override fun onPageStarted(view: WebView, url: String?, favicon: android.graphics.Bitmap?) {
            states[id] = (states[id] ?: BrowserPageState()).copy(error = null, progress = 5)
        }

        override fun doUpdateVisitedHistory(view: WebView, url: String?, isReload: Boolean) = record(id, view, url, "")

        override fun onPageFinished(view: WebView, url: String?) {
            upgraded.remove(id)
            record(id, view, url, view.title.orEmpty())
            states[id] = (states[id] ?: BrowserPageState()).copy(progress = 100)
        }

        override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
            if (request.isForMainFrame) states[id] = (states[id] ?: BrowserPageState()).copy(error = error.description?.toString() ?: "The page couldn't be loaded.")
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            // The page's process crashed or was killed for memory: a new view loads the tab again; unhandled, it would take the app down.
            discard(id)
            generation++
            return true
        }
    }

    private fun chrome(id: String) = object : WebChromeClient() {
        override fun onProgressChanged(view: WebView, newProgress: Int) {
            states[id] = (states[id] ?: BrowserPageState()).copy(progress = newProgress)
        }

        override fun onReceivedTitle(view: WebView, title: String?) = record(id, view, view.url, title.orEmpty())

        /** `target="_blank"` and `window.open` from a tap: a new tab. */
        override fun onCreateWindow(view: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message): Boolean {
            if (!isUserGesture) return false
            val transport = resultMsg.obj as? WebView.WebViewTransport ?: return false
            save(session.openWindow())
            transport.webView = make(view.context, session.selectedId)
            resultMsg.sendToTarget()
            return true
        }

        override fun onCloseWindow(window: WebView) = close(id)

        override fun onShowFileChooser(view: WebView, callback: ValueCallback<Array<Uri>>, params: FileChooserParams): Boolean {
            val choose = chooseFiles ?: return false
            choose(params.createIntent(), callback)
            return true
        }
    }
}

/**
 * Whether a file picker's answer may be handed to a web page. The answering app is whatever the reader picked, so it isn't trusted:
 * only `content:` addresses the picker granted this app the reading of, and none served by this app itself (which would hand the
 * page the app's own files).
 */
private fun isUploadable(context: Context, uri: Uri): Boolean {
    if (uri.scheme != "content") return false
    val authority = uri.authority?.substringAfterLast('@') ?: return false
    if (authority == context.packageName || authority.startsWith("${context.packageName}.")) return false
    if (context.packageManager.resolveContentProvider(authority, 0)?.packageName == context.packageName) return false
    // What the app could read anyway, but wasn't handed by the picker, isn't the reader's choice.
    return context.checkUriPermission(uri, Process.myPid(), Process.myUid(), Intent.FLAG_GRANT_READ_URI_PERMISSION) == PackageManager.PERMISSION_GRANTED
}

/** The row of open tabs, in place of the app bar's title: tap to switch, tap the current one for its menu, hold and drag to reorder. */
@Composable
fun BrowserTabRow(browser: BrowserModel, modifier: Modifier = Modifier) {
    val theme = LocalAppTheme.current
    val nav = LocalNav.current
    val reorder = rememberReorderState()
    var menu by remember { mutableStateOf<String?>(null) }
    val context = LocalContext.current
    Row(modifier.horizontalScroll(rememberScrollState()), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
        val tabs = browser.session.tabs
        for (tab in tabs) key(tab.id) {
            val selected = tab.id == browser.session.selectedId
            DisposableEffect(tab.id) { onDispose { reorder.bounds.remove(tab.id) } }
            Box {
                Row(
                    Modifier
                        .reorderable(reorder, tab.id) { dragged, onto -> browser.moveOnto(dragged, onto) }
                        .height(36.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(theme.onPrimary.copy(alpha = if (selected) 0.2f else 0.07f))
                        .clickable { if (selected) menu = tab.id else browser.select(tab.id) }
                        .padding(start = 10.dp, end = if (selected) 0.dp else 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(tab.label, Modifier.widthIn(max = 140.dp), fontSize = 13.sp, maxLines = 1, overflow = TextOverflow.Ellipsis, color = theme.onPrimary)
                    if (selected) Box(Modifier.size(36.dp).clickable(onClickLabel = "Close tab") { browser.close(tab.id) }, contentAlignment = Alignment.Center) {
                        Icon(Icons.Filled.Close, "Close tab", Modifier.size(16.dp), tint = theme.onPrimary)
                    }
                }
                DropdownMenu(menu == tab.id, { menu = null }) {
                    if (tabs.first().id != tab.id) DropdownMenuItem({ Text("Move Left") }, { menu = null; browser.moveBy(tab.id, -1) })
                    if (tabs.last().id != tab.id) DropdownMenuItem({ Text("Move Right") }, { menu = null; browser.moveBy(tab.id, 1) })
                    tab.url?.let { url ->
                        // (`externalLink` is always the system's browser.)
                        DropdownMenuItem({ Text("Open in System Browser") }, { menu = null; nav.externalLink = url })
                        DropdownMenuItem({ Text("Share") }, {
                            menu = null
                            val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, url)
                            runCatching { context.startActivity(Intent.createChooser(send, null)) }
                        })
                    }
                    DropdownMenuItem({ Text("Close Tab") }, { menu = null; browser.close(tab.id) })
                }
            }
        }
        IconButton({ browser.newTab() }) { Icon(Icons.Filled.Add, "New tab", tint = theme.onPrimary) }
    }
}

/** The browser's page: back, forward and the address, then the selected tab's page. */
@Composable
fun BrowserPage() {
    val model = LocalModel.current
    val browser = model.browser
    val nav = LocalNav.current
    val theme = LocalAppTheme.current
    val tab = browser.session.selected
    val state = browser.selectedState
    var history by remember { mutableStateOf(false) }

    val context = LocalContext.current
    var pending by remember { mutableStateOf<ValueCallback<Array<Uri>>?>(null) }
    val picker = rememberLauncherForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        val chosen = WebChromeClient.FileChooserParams.parseResult(if (result.data == null) Activity.RESULT_CANCELED else result.resultCode, result.data)
        pending?.onReceiveValue(chosen?.filter { isUploadable(context, it) }?.toTypedArray()?.takeIf { it.isNotEmpty() })
        pending = null
    }
    DisposableEffect(browser) {
        browser.openExternally = { nav.externalLink = it }
        browser.chooseFiles = { intent, callback ->
            pending?.onReceiveValue(null)
            pending = callback
            runCatching { picker.launch(intent) }.onFailure { pending = null; callback.onReceiveValue(null) }
        }
        onDispose { browser.chooseFiles = null; browser.pause() }
    }
    LifecycleEventEffect(Lifecycle.Event.ON_STOP) { browser.pause() }
    LifecycleEventEffect(Lifecycle.Event.ON_START) { browser.resume() }
    BackHandler(enabled = nav.panel == null && state.canGoBack) { browser.goBack() }

    Column(Modifier.fillMaxSize().background(theme.background)) {
        AddressRow(browser, tab, state, onHistory = if (model.prefs.keepsClosedTabHistory) ({ history = true }) else null)
        if (state.progress < 100) LinearProgressIndicator(progress = { state.progress / 100f }, Modifier.fillMaxWidth().height(2.dp))
        else HorizontalDivider(thickness = 0.5.dp, color = theme.outline)

        // The keyboard covers the window's bottom; what of it reaches this page (the bottom bar is under it too) is left out.
        val density = LocalDensity.current
        val root = LocalView.current
        var bottom by remember { mutableIntStateOf(0) }
        val keyboard = WindowInsets.ime.getBottom(density)
        val covered = if (keyboard > 0) (bottom - (root.rootView.height - keyboard)).coerceAtLeast(0) else 0
        Box(Modifier.weight(1f).fillMaxWidth().onGloballyPositioned { bottom = it.boundsInWindow().bottom.toInt() }) {
            Box(Modifier.fillMaxSize().padding(bottom = with(density) { covered.toDp() })) {
                if (tab.url == null && !browser.hasWebView(tab.id)) {
                    Column(Modifier.align(Alignment.Center).padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        Icon(Icons.Filled.Language, null, Modifier.size(48.dp), tint = theme.muted)
                        Text("Type an address or a search above.", color = theme.muted, fontSize = 14.sp)
                    }
                } else key(tab.id, browser.generation) {
                    AndroidView(
                        factory = { context -> browser.webView(context, tab) },
                        update = { it.onResume() },
                        onRelease = { it.onPause() },
                        modifier = Modifier.fillMaxSize(),
                    )
                }
                state.error?.let { message ->
                    Column(Modifier.fillMaxSize().background(theme.background).padding(32.dp), horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                        Text(message, color = theme.muted)
                        TextButton({ browser.reload() }) { Text("Try Again") }
                    }
                }
            }
        }
    }
    if (history) BrowserHistory(browser) { history = false }
    browser.download?.let { url ->
        AlertDialog(
            onDismissRequest = { browser.download = null },
            title = { Text("Download this file?") },
            text = { Text("It opens in your system browser, from ${Uri.parse(url).host ?: "this page"}.") },
            confirmButton = { TextButton({ browser.download = null; nav.externalLink = url }) { Text("Open") } },
            dismissButton = { TextButton({ browser.download = null }) { Text("Cancel") } },
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun AddressRow(browser: BrowserModel, tab: BrowserTab, state: BrowserPageState, onHistory: (() -> Unit)?) {
    val theme = LocalAppTheme.current
    val focus = LocalFocusManager.current
    // What is being typed; null shows the page's own address.
    var draft by remember(tab.id) { mutableStateOf<String?>(null) }
    Row(Modifier.fillMaxWidth().padding(horizontal = 4.dp, vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        for (forward in listOf(false, true)) {
            var menu by remember { mutableStateOf<List<Pair<Int, String>>>(emptyList()) }
            val enabled = if (forward) state.canGoForward else state.canGoBack
            Box {
                Box(
                    Modifier.size(40.dp).clip(RoundedCornerShape(20.dp)).combinedClickable(
                        enabled = enabled,
                        onLongClick = { menu = browser.backForward(forward) },
                        onClick = { if (forward) browser.goForward() else browser.goBack() },
                    ),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        if (forward) Icons.AutoMirrored.Filled.ArrowForward else Icons.AutoMirrored.Filled.ArrowBack,
                        if (forward) "Forward" else "Back",
                        tint = if (enabled) theme.tint else theme.muted.copy(alpha = 0.4f),
                    )
                }
                DropdownMenu(menu.isNotEmpty(), { menu = emptyList() }) {
                    for ((steps, label) in menu) DropdownMenuItem(
                        { Text(label, maxLines = 1, overflow = TextOverflow.Ellipsis, modifier = Modifier.widthIn(max = 280.dp)) },
                        { menu = emptyList(); browser.go(steps) },
                    )
                }
            }
        }
        Box(Modifier.weight(1f).padding(horizontal = 4.dp).clip(RoundedCornerShape(10.dp)).background(theme.muted.copy(alpha = 0.12f)).padding(horizontal = 12.dp, vertical = 8.dp)) {
            val shown = draft ?: tab.url.orEmpty()
            BasicTextField(
                shown, { draft = it },
                Modifier.fillMaxWidth(),
                singleLine = true,
                textStyle = TextStyle(fontSize = 14.sp, color = androidx.compose.material3.MaterialTheme.colorScheme.onBackground),
                cursorBrush = SolidColor(theme.tint),
                keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Uri, imeAction = ImeAction.Go, autoCorrectEnabled = false),
                keyboardActions = KeyboardActions(onGo = { val typed = draft; draft = null; focus.clearFocus(); typed?.let(browser::load) }),
                decorationBox = { field -> Box { if (shown.isEmpty()) Text("Search or enter address", fontSize = 14.sp, color = theme.muted); field() } },
            )
        }
        IconButton({ if (draft != null) { draft = null; focus.clearFocus() } else browser.reload() }, enabled = draft != null || tab.url != null) {
            Icon(if (draft != null) Icons.Filled.Close else Icons.Filled.Refresh, if (draft != null) "Cancel" else "Reload")
        }
        if (onHistory != null) IconButton(onHistory) { Icon(Icons.Filled.History, "History") }
    }
}

/** Where the tabs, open and closed, have been. Tapping a page opens it in the current tab. */
@Composable
private fun BrowserHistory(browser: BrowserModel, close: () -> Unit) {
    val theme = LocalAppTheme.current
    Dialog(close, DialogProperties(usePlatformDefaultWidth = false)) {
        Surface(Modifier.fillMaxSize().padding(16.dp), shape = RoundedCornerShape(16.dp), color = theme.background) {
            Column {
                Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp), verticalAlignment = Alignment.CenterVertically) {
                    TextButton({ browser.clearHistory() }, enabled = browser.session.history.isNotEmpty()) { Text("Clear") }
                    Text("History", Modifier.weight(1f).padding(horizontal = 8.dp), fontSize = 18.sp)
                    TextButton(close) { Text("Done") }
                }
                HorizontalDivider(color = theme.outline)
                if (browser.session.history.isEmpty()) Text("No history yet.", Modifier.padding(24.dp), color = theme.muted)
                LazyColumn(Modifier.fillMaxSize()) {
                    items(browser.session.recentHistory, key = { it.id }) { visit ->
                        Column(Modifier.fillMaxWidth().clickable { close(); browser.load(visit.url) }.padding(horizontal = 16.dp, vertical = 10.dp)) {
                            Text(visit.label, maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 14.sp)
                            Text(visit.url, maxLines = 1, overflow = TextOverflow.Ellipsis, fontSize = 12.sp, color = theme.muted)
                        }
                        HorizontalDivider(thickness = 0.5.dp, color = theme.outline.copy(alpha = 0.5f))
                    }
                }
            }
        }
    }
}

/** The browser's button beside the Accounts button: plain (no pill), highlighted while the browser is shown or under a scrubbing finger. */
@Composable
internal fun BrowserNavButton(selected: Boolean, modifier: Modifier = Modifier, onClick: () -> Unit) {
    val theme = LocalAppTheme.current
    val tint = androidx.compose.material3.MaterialTheme.colorScheme.onBackground
    Box(
        modifier.size(width = 40.dp, height = 52.dp).clip(RoundedCornerShape(20.dp))
            .background(if (selected) theme.tint.copy(alpha = 0.18f) else Color.Transparent)
            .clickable(onClickLabel = "Browser", onClick = onClick),
        contentAlignment = Alignment.Center,
    ) { Icon(Icons.Filled.Language, "Browser", tint = if (selected) theme.tint else tint) }
}
