//! The only way out for the link preview browser: a proxy on loopback that connects to public addresses and nothing else.
//!
//! A page is somebody else's program. It can redirect, load pictures and scripts, and call addresses of its own choosing, so checking
//! the link alone would not keep it from the cluster's internal network (and what it shows there would end up in the screenshot).
//! Every connection the browser makes comes here instead (`start_browser`), and a name is judged by the very addresses that are then
//! connected to, so it can't answer differently in between.

use std::net::SocketAddr;
use std::sync::OnceLock;
use std::time::Duration;

use tokio::io::{copy_bidirectional, AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};

use super::is_forbidden_ip;

const MAX_HEAD_BYTES: usize = 64 * 1024;
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);

/// Where specs serve their pages: the only non-public addresses let through, and only in a test build.
#[cfg(test)]
pub(crate) static ALLOWED_IN_TESTS: std::sync::Mutex<Vec<SocketAddr>> = std::sync::Mutex::new(Vec::new());

fn allowed(address: &SocketAddr) -> bool {
    #[cfg(test)]
    if ALLOWED_IN_TESTS.lock().unwrap_or_else(std::sync::PoisonError::into_inner).contains(address) {
        return true;
    }
    !is_forbidden_ip(address.ip())
}

/// The proxy's address, started on first use and kept for the life of the process.
pub(crate) fn preview_proxy_address() -> Result<SocketAddr, anyhow::Error> {
    static ADDRESS: OnceLock<SocketAddr> = OnceLock::new();
    if let Some(address) = ADDRESS.get() {
        return Ok(*address);
    }
    let listener = std::net::TcpListener::bind("127.0.0.1:0")?;
    listener.set_nonblocking(true)?;
    let address = listener.local_addr()?;
    // A thread and runtime of its own: the browser is driven by blocking calls, which must not be able to stall it.
    let runtime = tokio::runtime::Builder::new_current_thread().enable_all().build()?;
    std::thread::Builder::new().name("preview-proxy".to_string()).spawn(move || {
        runtime.block_on(async move {
            let listener = match TcpListener::from_std(listener) {
                Ok(listener) => listener,
                Err(e) => return log::error!("The link preview proxy could not start: {}", e),
            };
            loop {
                match listener.accept().await {
                    Ok((client, _)) => {
                        tokio::spawn(serve(client));
                    }
                    Err(e) => {
                        log::warn!("The link preview proxy could not accept a connection: {}", e);
                        tokio::time::sleep(Duration::from_millis(100)).await;
                    }
                }
            }
        })
    })?;
    Ok(*ADDRESS.get_or_init(|| address))
}

/// Connects to `authority` (`host:port`), at whichever of its addresses may be reached.
async fn connect(authority: &str) -> Option<TcpStream> {
    let addresses = tokio::net::lookup_host(authority).await.ok()?;
    for address in addresses.filter(allowed) {
        if let Ok(Ok(stream)) = tokio::time::timeout(CONNECT_TIMEOUT, TcpStream::connect(address)).await {
            return Some(stream);
        }
    }
    None
}

/// A request's head, and whatever arrived behind it.
async fn read_head(client: &mut TcpStream) -> Option<(String, Vec<u8>)> {
    let mut received = Vec::new();
    let mut buffer = [0u8; 4096];
    loop {
        let read = client.read(&mut buffer).await.ok().filter(|n| *n > 0)?;
        received.extend_from_slice(&buffer[..read]);
        if let Some(end) = received.windows(4).position(|w| w == b"\r\n\r\n") {
            let rest = received.split_off(end + 4);
            return Some((String::from_utf8(received).ok()?, rest));
        }
        if received.len() > MAX_HEAD_BYTES {
            return None;
        }
    }
}

async fn serve(mut client: TcpStream) {
    let Some((head, rest)) = read_head(&mut client).await else { return };
    let mut lines = head.split("\r\n");
    let mut request = lines.next().unwrap_or_default().split(' ');
    let (method, target, version) = (request.next().unwrap_or_default(), request.next().unwrap_or_default(), request.next().unwrap_or("HTTP/1.1"));

    // `CONNECT host:port` is a tunnel (https, websockets); anything else names a whole `http://` address.
    let tunnel = method == "CONNECT";
    let (authority, forwarded) = if tunnel {
        (target.to_string(), None)
    } else {
        let Ok(url) = reqwest::Url::parse(target) else { return refuse(client).await };
        let (Some(host), "http") = (url.host_str(), url.scheme()) else { return refuse(client).await };
        let path = match url.query() {
            Some(query) => format!("{}?{query}", url.path()),
            None => url.path().to_string(),
        };
        let mut forwarded = format!("{method} {path} {version}\r\n");
        for line in lines.filter(|line| !line.is_empty()) {
            let name = line.split(':').next().unwrap_or_default().to_ascii_lowercase();
            if !matches!(name.as_str(), "connection" | "proxy-connection" | "keep-alive") {
                forwarded.push_str(line);
                forwarded.push_str("\r\n");
            }
        }
        // One request to a connection: the next may be for somewhere else.
        forwarded.push_str("Connection: close\r\n\r\n");
        (format!("{}:{}", host, url.port_or_known_default().unwrap_or(80)), Some(forwarded))
    };

    let Some(mut server) = connect(&authority).await else { return refuse(client).await };
    let opened = match forwarded {
        Some(head) => server.write_all(head.as_bytes()).await,
        None => client.write_all(b"HTTP/1.1 200 Connection Established\r\n\r\n").await,
    };
    if opened.is_ok() && server.write_all(&rest).await.is_ok() {
        let _ = copy_bidirectional(&mut client, &mut server).await;
    }
}

async fn refuse(mut client: TcpStream) {
    let _ = client.write_all(b"HTTP/1.1 403 Forbidden\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").await;
    let _ = client.shutdown().await;
}
