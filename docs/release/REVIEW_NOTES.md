# Notes for App Review

Paste into App Store Connect → App Review Information → Notes.

---

lam runs open-weight language models entirely on the device with Apple's MLX
framework. There is no server and no account, so no demo login is needed.

**How to test**

1. Open the app, tap through the introduction and keep the suggested model.
   It downloads about 1 GB from Hugging Face, so Wi‑Fi is recommended.
2. Send a message. The answer is generated on the device.
3. Notebooks: open the sidebar → Notebooks → New, add a PDF or a link, wait for
   "Ready" and ask a question. Tap a number in the answer to see the source.
4. Audio overview: in the notebook menu choose "Audio overview". Two synthetic
   voices read a script the model writes from the sources; the screen says so.
5. Voice call: tap the waveform button. The first call downloads the speech
   models (about 790 MB).

Please test on a physical device: the iOS Simulator lacks the GPU features the
models need.

**What may raise questions**

- *Downloaded files.* Model weights are data (safetensors). The app downloads
  no executable code.
- *Mini apps.* The model can write a small HTML page at the user's request.
  It runs in a sandboxed WKWebView without network access and without access to
  the app's data. The only native effects are a short vibration and keeping what
  the user enters, on the device. The pages stay in the user's own list; there
  is no catalog or store. The user can export a page as an HTML file with the
  system share sheet; the app itself does not open such files as mini apps.
- *Network tools.* Link reading and weather can be turned off with one switch.
  Web search uses Wikipedia's public API by default. The user can switch to
  Tavily with their own API key, or to their own SearXNG server. The interface
  shows which service answered and links to every page used.
- *Generated content.* Answers come from third-party open models. The user can
  stop, delete or regenerate any answer; the app has no feed, sharing between
  users or public content.
- *Background audio* is used while the user listens to an audio overview of a
  notebook. A voice call goes on hold when the app leaves the screen: the model
  cannot run on the GPU in the background.
- *Increased memory limit* entitlement: weights take 1–3 GB of memory.
