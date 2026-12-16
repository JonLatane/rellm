package org.rellm.app.ui

import android.annotation.SuppressLint
import android.graphics.Color as AndroidColor
import android.webkit.JavascriptInterface
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.widthIn
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.foundation.clickable
import androidx.compose.material3.MaterialTheme
import org.rellm.core.content.SocialEmbed

/**
 * A link to another network's post, embedded as that network's own sandboxed frame (the web app's `SocialMediaEmbed`): a WebView that
 * loads a small wrapper page holding the frame. The page reports the frame's height (as the web app's `message` listener does), links
 * the frame opens go to the browser, and the "View post on ..." link is always shown under it.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
fun SocialEmbedView(embed: SocialEmbed, modifier: Modifier = Modifier) {
    val nav = LocalNav.current
    var height by remember(embed.src) { mutableFloatStateOf(embed.height.toFloat()) }
    Column(modifier.fillMaxWidth()) {
        val ratio = embed.ratio?.let { it.first to it.second }
        val shown = if (ratio != null) null else height
        AndroidView(
            modifier = Modifier.widthIn(max = embed.maxWidth.dp).fillMaxWidth().let { if (shown != null) it.height(shown.dp) else it.height((embed.maxWidth * (ratio?.second ?: 9.0) / (ratio?.first ?: 16.0)).dp.coerceAtMost(260.dp)) },
            factory = { context ->
                WebView(context).apply {
                    setBackgroundColor(AndroidColor.TRANSPARENT)
                    isVerticalScrollBarEnabled = false
                    isHorizontalScrollBarEnabled = false
                    overScrollMode = WebView.OVER_SCROLL_NEVER
                    settings.apply {
                        javaScriptEnabled = true
                        domStorageEnabled = true
                        allowFileAccess = false
                        allowContentAccess = false
                        mediaPlaybackRequiresUserGesture = true
                        cacheMode = WebSettings.LOAD_DEFAULT
                        setSupportMultipleWindows(false)
                    }
                    addJavascriptInterface(object { @JavascriptInterface fun height(px: Float) { post { if (px > 40f) height = px } } }, "RellmEmbed")
                    webViewClient = object : WebViewClient() {
                        // The frame is the only thing that loads here: anything else the page tries to open goes to the browser.
                        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
                            if (request.isForMainFrame && request.url.toString() != "about:blank") { nav.externalLink = request.url.toString(); return true }
                            return false
                        }
                    }
                    loadDataWithBaseURL("https://${java.net.URI(embed.src).host}/", wrapper(embed), "text/html", "utf-8", null)
                }
            },
            onRelease = { it.stopLoading(); it.destroy() },
        )
        Text("${embed.linkText} ↗︎", color = LocalAppTheme.current.tint, style = MaterialTheme.typography.bodySmall, modifier = Modifier.clickable { nav.externalLink = embed.link })
    }
}

private fun attr(text: String) = text.replace("&", "&amp;").replace("\"", "&quot;").replace("<", "&lt;")

private fun wrapper(embed: SocialEmbed): String {
    val ratio = embed.ratio
    val frame = if (ratio != null) "aspect-ratio:${ratio.first.toInt()}/${ratio.second.toInt()};" else "height:${embed.height.toInt()}px;"
    return """<!doctype html><html><head><meta name="viewport" content="width=device-width,initial-scale=1">
<style>html,body{margin:0;padding:0;background:transparent}iframe{border:0;width:100%;max-width:${embed.maxWidth.toInt()}px;$frame display:block}</style></head>
<body><iframe id="f" src="${attr(embed.src)}" title="${attr(embed.title)}" loading="lazy" allowfullscreen
 sandbox="allow-scripts allow-same-origin allow-popups allow-popups-to-escape-sandbox allow-presentation"
 allow="encrypted-media; picture-in-picture; fullscreen; clipboard-write"></iframe>
<script>
var f=document.getElementById('f');
window.addEventListener('message',function(e){
  try{
    var d=e.data; if(typeof d==='string'){try{d=JSON.parse(d)}catch(x){return}}
    var h=null;
    if(d&&d.type==='MEASURE'&&d.details&&d.details.height){h=d.details.height}
    else if(d&&d['twttr.embed']&&d['twttr.embed'].method==='twttr.private.resize'){var p=d['twttr.embed'].params;if(p&&p[0]&&p[0].height)h=p[0].height}
    else if(d&&d.method==='twttr.private.resize'&&d.params&&d.params[0]&&d.params[0].height){h=d.params[0].height}
    if(h){f.style.height=h+'px';RellmEmbed.height(h)}
  }catch(x){}
});
</script></body></html>"""
}
