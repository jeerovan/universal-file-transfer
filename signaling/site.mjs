const repo = 'https://github.com/jeerovan/universal-file-transfer'
const releases = repo + '/releases'
const origin = 'https://globalsend.jeero.one'

const brand = `<a class="brand" href="/"><img src="/globalsend.svg" width="44" height="44" alt="">GlobalSend</a>`
const external = `<svg class="external" viewBox="0 0 16 16" aria-hidden="true"><path d="M3 13 13 3M3 3h10v10" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round"/></svg>`

function document(title, description, path, content) {
  return `<!doctype html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="color-scheme" content="light dark">
  <title>${title}</title>
  <meta name="description" content="${description}">
  <link rel="canonical" href="${origin}${path}">
  <link rel="icon" href="/globalsend.svg" type="image/svg+xml">
  <link rel="stylesheet" href="/site.css">
</head>
<body>
  <a class="skip" href="#main">Skip to content</a>
  <header class="wrap">
    ${brand}
    <nav aria-label="Main">
      <a href="/#how">How it works</a>
      <a href="/privacy"${path === '/privacy' ? ' aria-current="page"' : ''}>Privacy</a>
      <a href="${repo}">GitHub ${external}</a>
    </nav>
  </header>
  <main id="main" class="wrap">${content}</main>
  <footer class="wrap">
    <span>© 2026 Jeerovan</span>
    <a href="/privacy">Privacy policy</a>
    <a href="/support">Support</a>
  </footer>
</body>
</html>`
}

const windows = `<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M1 1h10.25v10.25H1zm11.75 0H23v10.25H12.75zM1 12.75h10.25V23H1zm11.75 0H23V23H12.75z"/></svg>`
const linux = `<svg viewBox="0 0 30 32" aria-hidden="true">
  <path d="M14.4 1C8.5 1 9.1 7 8.5 10.7 8 14 2.1 19.7 3 24.1l3.2 3.6c4.1 2.6 13 2.7 17.7 0l3.3-4.9c-.4-4-4.5-8.1-5.2-12.3C21.5 5 20.6 1 14.4 1Z"/>
  <path d="M14.6 10.3c-2.4 0-3.2 3.3-4.8 6.1C7.4 21 7.1 26.8 15 27c7.1.1 8-5 4.7-10.3-1.7-2.9-2.7-6.4-5.1-6.4Z" fill="var(--button)"/>
  <g stroke="var(--button)" stroke-width="1.2"><path d="m10.8 10.1 3.8-1.7 4 1.7-4 2.3zM7 21c-2.4-.1-2 2.4-4.3 3-1.3.4-1.7.6-1.1 2.8.3 1.3-.8 2.2 1.8 2.7 3.6.7 9.1 3.1 8.4-1.2-.4-2.2-3.2-7.3-4.8-7.3Zm16 0c2.4-.1 2 2.4 4.3 3 1.3.4 1.7.6 1.1 2.8-.3 1.3.8 2.2-1.8 2.7-3.6.7-9.1 3.1-8.4-1.2.4-2.2 3.2-7.3 4.8-7.3Z"/></g>
  <g fill="var(--button)"><ellipse cx="12.3" cy="7" rx="1.25" ry="1.8"/><ellipse cx="17" cy="7" rx="1.25" ry="1.8"/></g>
</svg>`

const home = document('GlobalSend — Direct file transfers between devices',
  'Send files directly over Wi-Fi or the internet. Get GlobalSend for Windows and Linux, with Android, iOS and macOS coming soon.', '/', `
  <section class="hero" aria-labelledby="title">
    <div class="intro">
      <h1 id="title">Send files,<br><em>anywhere.</em></h1>
      <p>Share files directly between devices over Wi&#8209;Fi or the internet. No account or cloud storage required.</p>
      <div class="downloads">
        <a href="${releases}" aria-label="Download GlobalSend for Windows from GitHub Releases">${windows} Windows ${external}</a>
        <a href="${releases}" aria-label="Download GlobalSend for Linux from GitHub Releases">${linux} Linux ${external}</a>
      </div>
      <p class="formats">64-bit downloads on GitHub</p>
    </div>
    <img class="globe" src="/flight.svg" width="620" height="510" alt="">
  </section>
  <section class="stores" aria-labelledby="soon">
    <h2 id="soon">Coming soon</h2>
    <div class="store">
      <svg viewBox="0 0 32 34" aria-hidden="true"><path d="m4 2 14 14 4.8-4.8L7.4 2Q5.4.8 4 2ZM2.7 3.5v27L16.4 17ZM4 32q1.3 1.2 3.4 0l15.4-9.2-4.8-4.8Zm15.4-15 5 4.8 5.1-3q2.6-1.8 0-3.6l-5.1-3Z"/></svg>
      <div>Google Play<small>Android</small></div>
    </div>
    <div class="store">
      <svg viewBox="0 0 32 36" aria-hidden="true"><path d="M25 18c0-4 3-6.5 4.2-7.1C24 4.2 18.4 9 16 9c-3 0-6.2-3.3-11 .2C-2.7 15 3.3 29 7.8 33c3.2 3 5.4-.1 8.7-.1 3.2 0 5.3 2.9 8.4 0 2-1.9 4.2-5.6 5.1-8C28.5 24.2 25 22 25 18ZM22.8.6c-4.2.4-7.3 3.7-7.2 7.1 4.1.5 7.4-3.8 7.2-7.1Z"/></svg>
      <div>App Store<small>iOS</small></div>
    </div>
    <div class="store">
      <svg viewBox="0 0 34 32" aria-hidden="true"><rect x="2" y="2" width="30" height="22" rx="3" fill="none" stroke="currentColor" stroke-width="2.4"/><path d="M2 18h30v4H2zm12 5h6l1 5h4v2H9v-2h4z"/></svg>
      <div>Mac App Store<small>macOS</small></div>
    </div>
  </section>
  <section id="how" aria-labelledby="steps">
    <h2 id="steps">How it works</h2>
    <ol>
      <li><h3>Pair your devices</h3><p>Scan the QR or choose a nearby device on Wi-Fi or Ethernet. For Internet pairing, enter the six words below the other device’s QR and tap Join. Older versions can share a QR image privately.</p></li>
      <li><h3>Choose your files</h3><p>Either device can send. Select one or more files, then tap <strong>Send</strong>. The other person reviews the list and chooses what to accept.</p></li>
      <li><h3>Transfer directly</h3><p>The devices encrypt the transfer and verify each file before saving. Stay paired to send more files in either direction.</p></li>
    </ol>
    <p class="tip"><strong>Offline?</strong> Connect both devices to the same Wi-Fi network or personal hotspot. Local transfers work without internet access.</p>
  </section>`)

const privacy = document('Privacy policy — GlobalSend',
  'How GlobalSend handles files, device names, invitations and connection details on your devices and when you visit this website.', '/privacy', `
  <article class="policy">
    <a class="back" href="/">← GlobalSend</a>
    <h1>Privacy policy</h1>
    <p class="date">Effective <time datetime="2026-12-29">29 December 2026</time></p>
    <p class="lead">GlobalSend sends files directly between the devices you pair. Jeerovan, the developer of GlobalSend, does not receive or store your files on a server.</p>
    <p>This policy covers the GlobalSend app and this website. You can use the app without an account. GlobalSend does not sell your information or use advertising or analytics trackers.</p>

    <h2>Device names and pairing</h2>
    <p>GlobalSend generates a device name and saves it locally. You can change it in the app. While nearby discovery is active, devices on the same Wi-Fi or Ethernet network can see your device name, platform and connection details. Avoid putting personal information in your device name.</p>
    <p>Your device name is included in the QR and sent to the paired device. The QR contains temporary connection details and a secret. Versions with word pairing also show six words that let someone join the same invitation. Keep both private. Anyone with either may be able to pair until the invitation is used or expires. A sharing app may keep a copy.</p>
    <p>GlobalSend uses the six words on your device to generate temporary credentials. It broadcasts a verification value on the local network during discovery and uses separate credentials for internet pairing. It does not send the words themselves to the Worker. Only enter the words shown in GlobalSend.</p>

    <h2>Files you send and receive</h2>
    <p>When you send an offer, the paired device receives file names, sizes and fingerprints used to check integrity. The recipient chooses which files to accept before their contents transfer. The encrypted connection runs directly between devices, using HTTPS locally or WebRTC over the internet. Each device can learn the other’s network address.</p>
    <p>The recipient controls saved copies. Files may include embedded information such as photo locations. Review what you send. Deleting your original cannot remove someone else’s copy.</p>

    <h2>Internet pairing and Cloudflare</h2>
    <p>Local transfers work offline. When internet access is available, the app can contact our Cloudflare Worker to prepare an internet invitation while the pairing screen is open, even if you later transfer locally.</p>
    <p>The Worker handles IP addresses, temporary room identifiers and credentials, and network descriptions needed to connect the two devices. Cloudflare’s STUN service helps the devices learn their public network addresses for WebRTC. The signaling service does not receive the QR invitation secret, the file list or the file contents. GlobalSend does not use a file relay.</p>
    <p>An unused internet room expires after five minutes. Connection setup ends within 90 seconds of joining. To limit abuse, the Worker briefly stores an identifier derived from the connecting IP address, request type, timing and temporary reservation identifiers. A scheduled cleanup removes expired records, normally within minutes. These are separate from Cloudflare’s own infrastructure records.</p>

    <h2>Permissions and storage on your device</h2>
    <ul>
      <li><strong>Camera and photos.</strong> The camera reads QR codes when you choose to scan. Older versions also let you select a saved QR image. GlobalSend reads the code on your device.</li>
      <li><strong>Local network.</strong> Network access enables nearby discovery, pairing and transfers. You can manage available permissions in system settings.</li>
      <li><strong>Files and media.</strong> The app reads files you select and writes files you accept. Depending on the platform, photos and videos may go to your photo library. Other files normally go to Downloads or Files.</li>
    </ul>
    <p>The app may keep temporary copies for preparation, transfer, previews or retries. It normally removes working copies when they are no longer needed. An interrupted operation may leave local data until the app or operating system clears it. Your device’s backup or photo sync settings can affect where saved files are copied.</p>
    <p>You can delete saved files and QR images in your file manager or photo library. Clear app data where supported to remove local settings. Uninstalling the app may leave files in shared folders or your photo library.</p>

    <h2>This website and other services</h2>
    <p>This site does not set tracking cookies. Cloudflare hosts it and processes web requests, including IP addresses and browser information, to deliver and protect the service. See the <a href="https://www.cloudflare.com/privacypolicy/">Cloudflare privacy policy</a>. Desktop downloads and the public issue tracker open GitHub, which handles those visits under the <a href="https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement">GitHub privacy statement</a>.</p>

    <h2>Contact and changes</h2>
    <p>For privacy questions, email Jeerovan using the address on the <a href="/support">GlobalSend support page</a>. Please leave out file contents, network details, QR codes and six-word invitations.</p>
    <p>We will update this page and its effective date when our practices change.</p>
  </article>`)

const support = document('GlobalSend support',
  'Contact GlobalSend support for help pairing devices, transferring files or finding a saved file.', '/support', `
  <article class="policy">
    <a class="back" href="/">← GlobalSend</a>
    <h1>GlobalSend support</h1>
    <p class="lead">Need help with a transfer? Email <a href="mailto:jeerovan@gmail.com">jeerovan@gmail.com</a>.</p>
    <p>Tell us which devices, operating systems and GlobalSend versions you used, what you tried and what happened. Leave out QR codes, six-word invitations, network addresses, file names and file contents.</p>

    <h2>Having trouble connecting?</h2>
    <ul>
      <li>Open GlobalSend on both devices and keep it in the foreground. For local transfers, use the same network and allow local network access when prompted.</li>
      <li>If an invitation expired, scan the current QR code or enter the new six words. Word pairing needs internet access on both devices.</li>
      <li>If the network blocks a direct connection, connect both devices to the same Wi-Fi network or hotspot and pair again.</li>
    </ul>

    <h2>Where did my file go?</h2>
    <p>Tap or click the file on the transfer receipt to open it. On a computer, check Downloads. On iPhone or iPad, look in Photos or open Files and choose On My iPhone or On My iPad, then GlobalSend. On Android, check Downloads or your gallery.</p>

    <h2>Report a bug or suggest a feature</h2>
    <p>You can also use the <a href="${repo}/issues">GitHub issue tracker</a>. Reports are public, so please leave out personal details. For privacy questions, use the email address above.</p>
  </article>`)

const pages = new Map([
  ['/', home],
  ['/privacy', privacy], ['/privacy/', privacy],
  ['/support', support], ['/support/', support],
])
const headers = {
  'Content-Type': 'text/html; charset=utf-8',
  'Content-Security-Policy': "default-src 'none'; style-src 'self'; img-src 'self'; base-uri 'none'; frame-ancestors 'none'; form-action 'none'",
  'Permissions-Policy': 'camera=(), microphone=(), geolocation=()',
  'Referrer-Policy': 'no-referrer',
  'X-Content-Type-Options': 'nosniff',
  // Keep the edge from injecting analytics into these script-free pages.
  'Cache-Control': 'public, max-age=300, no-transform',
}

export function siteResponse(path, method) {
  const html = pages.get(path)
  if (html) return new Response(method === 'HEAD' ? null : html, {status: 200, headers})
}
