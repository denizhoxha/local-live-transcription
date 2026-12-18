# Test plan

Covers the three properties that matter most: it starts and stops correctly,
by hand and automatically (requirement 1), it never writes audio to disk (requirement 3), and it never
uses the network unless a model connection has been set up (requirement 7).

Setup for all tests: build and launch the app, grant the two permissions,
choose a transcripts folder in Settings, and make sure the language's speech
model is installed. Commands are run from the repository root. They assume:

```bash
APP="build/Build/Products/Debug/Local Live Transcription.app"
```

```bash
BUNDLE=io.github.denizhoxha.LocalLiveTranscription
```

## 0. Microphone

Open **Settings… › Microphone**, choose the microphone you use for calls,
press **Test Microphone** and say a sentence.

Expected: the level bar moves, the sentence appears, and the result reads
"<microphone> works." A silent or virtual device reports "No sound at all".

### Choosing the microphone

| # | Step | Expected |
|---|---|---|
| 0.e | Connect a headset while **Settings… › Microphone** is open. | Within a couple of seconds it appears in **Use for Me** and in the test's list. |
| 0.f | **Use for Me** on *Automatic*. Start a call in an app that uses the headset and speak. | Hovering over the **Me** meter names the headset; your words appear as **Me**. |
| 0.g | Choose the Mac's own microphone in **Use for Me** during that call and speak. | The meter's tooltip changes to that microphone within a moment; your words still appear. |
| 0.h | Mute yourself in the call app with a headset that mutes in hardware. | After about 15 s: "No sound from the microphone … If you are muted in the call, that is expected…". Unmute and speak: the warning goes away. |
| 0.i | Disconnect the chosen microphone. | The app falls back to the automatic choice; the picker shows *Not connected*. |

### Sensitivity

| # | Step | Expected |
|---|---|---|
| 0.a | **Microphone sensitivity** at *Off*. Run the microphone test and say nothing while a radio or a voice is audible from across the room. | The far-away speech is written down. |
| 0.b | Raise the slider until the level bar stays left of the line for that background sound, and repeat. | The bar is grey, nothing is written, and the result says everything was quieter than the minimum loudness. |
| 0.c | Same setting, speak normally at the Mac. | The bar goes past the line and turns coloured; your sentence appears complete, first and last word included. |
| 0.d | Start a transcript with the same background sound, then stop. | No **Me** lines from the background. The log's microphone line shows `minimum loudness` above zero and a `too faint` count. |

If a call's **Me** side is ever missing, the app's log has one line per call
that says which microphone was used and where the audio went (numbers only):

```bash
/usr/bin/log show --last 1h --info --predicate 'subsystem == "io.github.denizhoxha.LocalLiveTranscription"' --style compact
```

## 1. Starting and stopping

### By hand

| # | Step | Expected |
|---|---|---|
| 1.a | **When a call starts** set to *Do nothing*. Run `swift Tests/hold-mic.swift 10`. | Nothing starts and nothing is asked. The log stays empty and the icon stays outlined. |
| 1.b | Choose **Start Transcription**, then `say "hello from the call"`. | The log shows `started by the user: starting` then `transcribing`; the icon becomes filled; the sentence appears as **Others**. No other app needs to be using the microphone. |
| 1.c | Choose **Stop Transcription**. | The log shows `stopping` then `stopped: …`; the file is closed; the icon goes back to outlined. |

| 1.d | **When the call ends** set to *Stop automatically*. Start by hand, then run `swift Tests/hold-mic.swift 10`. | About 3 s after the helper prints `released`, the log shows `call ended: stopping automatically` and the file is closed. |
| 1.e | Set it to *Ask me* (the default) and repeat 1.d. | The log shows `call ended: asking whether to stop` and a small window appears with a three-second countdown. Left alone, the log shows `no answer: stopping` and the file is closed. **Stop Transcription** closes it at once; **Keep Transcribing** leaves the transcript running. Running the helper again within the three seconds makes the window go away and the transcript continues. |
| 1.e2 | In Settings set **Wait for an answer** to 8 seconds and repeat 1.e, answering nothing. | The countdown starts at 8 and `no answer: stopping` is logged about 8 s after `asking whether to stop`. Set it back to 3 afterwards. |

1.b can also be run without clicking (add `-endOfCall stop` for 1.d): `open "$APP" --args -startNow YES`.

### Asking when a call starts (the default)

| # | Step | Expected |
|---|---|---|
| 1.f | **When a call starts** set to *Ask me*. Run `swift Tests/hold-mic.swift 15`. | Within about a second the log shows `call detected: asking whether to start` and a small window appears. Nothing is transcribed yet. |
| 1.g | Press **Start Transcription**. | The log shows `started by the user: starting` then `transcribing`; the icon becomes filled. |
| 1.h | Repeat 1.f and press **Not Now**. | Nothing starts, and the window does not come back during that call. It appears again on the next call. |
| 1.i | Repeat 1.f and answer nothing. | About 3 s after the helper prints `released`, the window goes away by itself. |

### A second call during a call

`swift Tests/hold-mic.swift N` twice, in two terminals, stands in for two
call apps.

| # | Step | Expected |
|---|---|---|
| 1.j | Start a transcript, run the helper for 20 s, and a few seconds later a second helper for 8 s. | When the second one starts the log shows `second app on the microphone (…): asking` and a small window offers **New Transcript** and **Keep in This One**. The first helper starting did not ask. |
| 1.k | Press **New Transcript**. | The log shows `closing this transcript to start a new one`, `stopped: … <file>.md`, then `starting` and `transcribing` within a moment. Speech after that lands in a second file. |
| 1.l | Repeat 1.j and press **Keep in This One**. | Nothing changes; one file. |
| 1.m | Set **When a second app starts a call** to *Start a new transcript* and repeat 1.j. | The split of 1.k happens without a question. With *Keep one transcript* the log only notes the second app. |

1.m without clicking: add `-secondCall newTranscript` (or `keep`) to the `open … --args` line.

### Automatically

Set **When a call starts** to *Start automatically* first (or launch with
`open "$APP" --args -startOfCall automatic`).

Watch the app's state log in one terminal (it logs state changes only, never
transcript text). The full path matters in zsh, where `log` is a shell builtin:

```bash
/usr/bin/log stream --info --predicate 'subsystem == "io.github.denizhoxha.LocalLiveTranscription"' --style compact
```

| # | Step | Expected |
|---|---|---|
| 1.1 | App idle, no app using the microphone. | Menu-bar icon is outlined. Menu says "Waiting for a call". |
| 1.2 | In a second terminal run `swift Tests/hold-mic.swift 20` (stands in for a call app; the terminal needs Microphone permission). Speak a sentence. | Within about 1 s the log shows `starting` then `transcribing`, and the icon becomes filled. The spoken sentence appears in the app's window as **Me**. |
| 1.3 | While 1.2 is running, play speech through the Mac: `say "this is the other side of the call"`. | The sentence appears as **Others**. |
| 1.4 | Wait for the helper to print `released`. | About 3 s later the log shows `stopping` then `stopped: N Me lines, N Others lines, <file>.md`, and the icon goes back to outlined. A new `YYYY-MM-DD_HH-MM-SS.md` is in the transcripts folder with the **Me** and **Others** lines. |
| 1.5 | Repeat 1.2 without speaking and without playing anything. | Starts and stops as before. The log ends with `no file (nothing was said)` and no file is created. |
| 1.6 | Repeat with a real call app (FaceTime, Zoom, Meet in a browser). | Same start and stop behaviour, with no button pressed. |

| 1.7 | Choose **Mute Me**, then repeat 1.2 and 1.3. | **Others** is transcribed, nothing appears as **Me**, and the log line says `mic muted` with `buffers 0`. |
| 1.8 | During an automatically started call choose **Stop Transcription**. | The call's file is closed at once. It does not start again while the same app still holds the microphone; the next call starts a new transcript. |

1.7 can also be run without clicking, by launching the app with
`open "$APP" --args -startOfCall automatic -muteMe YES`.

The app's own use of the microphone must not keep it running: 1.4 passing
proves that, because the app is itself capturing when the helper lets go.

## 2. The transcript window

| # | Step | Expected |
|---|---|---|
| 2.a | Start a transcript with the window open and play speech (`say "…"`, twice, a few seconds apart). | One reading column: **Others** and the time in the margin, the words beside it. Words appear grey while spoken and turn solid; sentences close together join one paragraph. |
| 2.b | Speak as well. | Your paragraph is labelled **Me** in the accent colour with a bar beside it. |
| 2.c | Let the transcript grow past the window, then scroll up. | The text stays where you are while new words arrive, and **Jump to latest** appears. Pressing it returns to the end and following resumes. |
| 2.d | Press ⌘F and type a word that was said. | Matches are highlighted, the count is shown, Return goes to the next one, Esc closes the bar. |
| 2.e | Press the compact-view button in the strip (or **Show Compact View** in the menu). | A small window appears above all apps with the time and the last lines. Its Mute Me and Stop work; its arrows button opens the full window and closes it. Clicking it does not take the keyboard from the app you were in. |

2.e can be opened without clicking: `open "$APP" --args -showCompact YES -showMain YES`.

## 3. No audio is written to disk

Static checks:

```bash
grep -rnE "AVAudioFile|ExtAudioFile|AudioFileCreate|AVAssetWriter|AVAudioRecorder|temporaryDirectory|NSTemporaryDirectory|mkstemp" LocalLiveTranscription --include='*.swift'
```

Expected: no output. The source never names an API that can write an audio
file or a temp file.

```bash
for f in "$APP"/Contents/MacOS/*; do nm -u "$f"; done | grep -ciE "AVAudioFile|ExtAudioFile|AudioFileCreate|AVAssetWriter|AVAudioRecorder"
```

Expected: `0`. The compiled binary does not link any of them either.

Dynamic check. The app is sandboxed, so the only places it is able to write
are its own container (which includes its temp directory) and the transcripts
folder you chose. Create a marker, run a call, then list every file the call
left behind in those places:

```bash
touch /tmp/llt-marker
```

Run test 1.2–1.4 (speak, and play audio), then, with `FOLDER` set to your
transcripts folder:

```bash
find "$FOLDER" ~/Library/Containers/$BUNDLE -type f -newer /tmp/llt-marker -exec file {} +
```

Expected: exactly one new `.md` file, reported as text, plus at most
preference and cache `.plist`/database files. No file that `file` reports as
audio or generic `data` of a size that grows with call length.

While a call is being transcribed, also confirm that no audio file is open:

```bash
lsof -p "$(pgrep -x 'Local Live Transcription')" | grep -iE "\.(wav|caf|m4a|aac|aif|aiff|mp3|pcm|raw)$"
```

Expected: no output.

Optional, strongest form (needs `sudo`): trace every file the process writes
during a call and check that the `.md` is the only thing written.

```bash
sudo fs_usage -w -f filesys "Local Live Transcription" | grep -E "WrData|write|open.*W"
```

## 7. No network connection

Static checks:

```bash
codesign -d --entitlements - --xml "$APP" | plutil -p -
```

Expected: `com.apple.security.app-sandbox` is `true`,
`com.apple.security.network.client` is `true` (outgoing connections, for the
optional model connection) and `com.apple.security.network.server` does not
appear: the app cannot accept connections.

```bash
grep -rlE "URLSession|URLRequest|NWConnection|NWListener|CFSocket|CFStream|import Network|WKWebView" LocalLiveTranscription --include='*.swift'
```

Expected: exactly one file, `LocalLiveTranscription/ModelConnection.swift`.
All network code is there, and every request in it goes to the base URL from
Settings.

Dynamic checks, with **Settings… › Model › Base URL** empty, while
a call is being transcribed (test 1.2–1.3):

```bash
lsof -a -i -p "$(pgrep -x 'Local Live Transcription')"
```

Expected: no output. The process holds no network socket.

```bash
nettop -P -L 1 -p "$(pgrep -x 'Local Live Transcription')"
```

Expected: only the header line, or a row with zero bytes in and out.

Finally, turn Wi-Fi off (and unplug Ethernet) and repeat test 1.2–1.4.
Expected: identical behaviour. Transcription does not depend on a connection.

### With a model connection

`Tests/mock-model-server.py` stands in for a model server on this Mac:

```bash
python3 Tests/mock-model-server.py
```

| # | Step | Expected |
|---|---|---|
| 7.a | Base URL `http://127.0.0.1:8765/v1`, press **Load Available Models**, choose one, press **Test Connection**. | "2 models found.", then "The model answered. The connection works." The server prints one `GET` and one `POST`. |
| 7.b | Open a stored call and press **Suggest Name**. | The call is renamed "Mock Named Call", keeps its date and time, and stays selected. The server prints the start of the transcript text it was sent. |
| 7.c | Turn on **Name calls automatically when they end** and transcribe a short call. | The log shows `naming: asking the model` then `naming: call renamed`. |
| 7.d | Base URL `https://example.com/v1` with **Allow a server on another computer** off, then repeat 7.c. | The log shows `naming failed: example.com is another computer…`. Nothing is sent and the call keeps its date-and-time name. |
| 7.e | Stop the mock server and repeat 7.b. | "Could not reach the server…" under the call's title. The call is not renamed. |

### Key helper

Put this in the scripts folder (**Settings… › Model › Open Scripts Folder**)
as `mock-helper.sh` and make it executable. It hands out a new token on every
run, with the base URL:

```bash
#!/bin/sh
n=$(( $(cat /tmp/helper-count 2>/dev/null || echo 0) + 1 )); echo $n > /tmp/helper-count
echo "{\"token\": \"test-token-$n\", \"base_url\": \"http://127.0.0.1:8765/v1\"}"
```

Start the mock server so that it accepts only the second token:

```bash
rm -f /tmp/helper-count; MOCK_TOKEN=test-token-2 python3 Tests/mock-model-server.py
```

| # | Step | Expected |
|---|---|---|
| 7.f | Base URL empty, **Key helper** `mock-helper.sh`, model `mock-a`. Press **Test Connection**. | "The model answered. The connection works." The server prints `401 for Bearer test-token-1`, then a `POST` with `Bearer test-token-2`: the script was run again after the refusal. `/tmp/helper-count` contains `2`. |
| 7.g | Press **Test Connection** again within five minutes. | One `POST` with `Bearer test-token-2`; the count stays `2`, the result was reused. |
| 7.h | Make the script print a line before the JSON. Quit and reopen the app, then **Test Connection**. | "The key helper printed something besides the key…" The server prints nothing. |
| 7.i | Enter a name that is not in the folder. | "There is no script named … in the scripts folder." |

| 7.j | The broker is in the scripts folder (`./install.sh` puts it there). Restart the mock server with `MOCK_TOKEN=test-token-2`. **Key helper**: `node -e 'console.log(JSON.stringify({token:"test-token-2",base_url:"http://127.0.0.1:8765/v1"}))'` (any program on your PATH that prints the same JSON will do). **Test Connection**. | "The model answered. The connection works." The program was found through the broker and the quoted argument arrived in one piece. |
| 7.k | **Key helper**: `no-such-token-tool`. **Test Connection**. | "…'no-such-token-tool' was not found on your PATH." The server prints nothing. |
| 7.l | Delete `run-from-path.sh` from the scripts folder and repeat 7.j. | "… the helper that runs programs from your PATH is not installed. Run ./install.sh again…" |

Delete `mock-helper.sh` from the scripts folder afterwards.

### Summaries

The mock server answers a summary request with one point and one task per
part it was asked for.

| # | Step | Expected |
|---|---|---|
| 7.m | With the mock server running and the connection from 7.c, pick a stored call, open its **Summary** tab and press **Summarize**. | The server prints `summary asked with parts: ['Overview', 'Decisions', …]` matching the profile. The tab shows each part with a timed point and a task marked **Me**. A file `<call name>.summary.md` is beside the transcript. |
| 7.n | Click the time in front of a point. | The view switches to the transcript, at the line spoken then. |
| 7.o | Tick a task, pick another call, come back. | The task is still ticked; the file has `- [x]`. |
| 7.p | In **Settings › Profiles** add a part "Risks" to the profile, then **Summarize Again**. | The server prints the new list of parts; the tab shows a Risks part. |
| 7.q | Rename the call, then move it to the Trash. | The summary file is renamed with it, then both files are in the Trash. The call list never shows a summary file as a call. |
| 7.r | Turn on **Summarize when the call ends** and repeat 1.d. | The log shows `summary: asking the model` then `summary: saved`. With automatic naming on as well, `naming: call renamed` comes first and the summary file has the new name. |
| 7.s | Clear the Base URL. | Calls without a summary have no Summary tab; no connection is made (7.a). |

7.r without clicking: `open "$APP" --args -startNow YES -endOfCall stop -modelBaseURL http://127.0.0.1:8765/v1 -modelID mock-a -autoName YES -autoSummarize YES`, then `say` a sentence and run `swift Tests/hold-mic.swift 4`.

7.c without clicking: `open "$APP" --args -startNow YES -endOfCall stop -modelBaseURL http://127.0.0.1:8765/v1 -modelID mock-a -autoName YES`, then `say` a sentence and run `swift Tests/hold-mic.swift 4`.

Note: pressing **Download** for a language model in Settings makes macOS fetch
that model from Apple. The download is done by a system service, not by this
app, and never happens unless you press the button. Run the tests above with
the model already installed.
