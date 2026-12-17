# Local Live Transcription

A macOS menu-bar app that transcribes your calls automatically, entirely on
your Mac.

- **Starts by itself.** When any other app starts using the microphone, it
  begins transcribing. When the microphone is released, it stops and closes the
  file. There is no record button.
- **Both sides of the call.** Your microphone is labelled **Me**; everything
  the Mac plays is labelled **Others**. Works with any call app.
- **No audio is kept.** Audio exists only as in-memory buffers on its way to
  the speech recogniser. Nothing audio is ever written to disk, temp files
  included.
- **Apple's on-device speech recognition** (`SpeechAnalyzer` with
  `SpeechTranscriber`). English by default; the language is a setting.
- **Live transcript window** that shows the text as it is spoken: others on
  the left, you on the right, with a level meter per channel.
- **Library of past calls** in the same window. Pick one to read it, rename
  it, copy it as plain text, show it in Finder or move it to the Trash.
- **One Markdown file per call**, in a folder you choose, named by date and
  time (`2026-12-17_14-03-22.md`). Text only.
- **Fully local and free.** No network access, no analytics, no accounts, no
  API keys, no third-party dependencies. The app is sandboxed *without* the
  network entitlement, so macOS itself refuses it any connection.

```markdown
# Call 2026-12-17 14:03

**Others** [14:03:31]: So the price tooltip, is that per line item?

**Me** [14:03:38]: Per bay, because the front desk can't see the tech column.
```

## Requirements

- Apple silicon Mac
- macOS 26 or later
- Xcode 26 or later

## Build

1. Clone the repository and open `LocalLiveTranscription.xcodeproj` in Xcode.
2. Recommended: set up signing so macOS remembers the permissions you grant.
   Copy `Local.xcconfig.example` to `Local.xcconfig` and put your Apple
   Developer team ID in it (a free Apple ID team works). Without this the app
   is signed ad hoc ("Sign to Run Locally"), which still runs, but macOS treats
   every rebuild as a new app and asks for the permissions again.
3. Press **Run** (⌘R), or build from the command line:

   ```bash
   xcodebuild -project LocalLiveTranscription.xcodeproj -scheme LocalLiveTranscription -configuration Release -derivedDataPath build build
   ```

   The app is then at `build/Build/Products/Release/Local Live Transcription.app`.
   Copy it to `/Applications` if you want to keep it.

The project file is generated from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen) and committed, so XcodeGen is
only needed if you change `project.yml`.

## Permissions

The app asks for all three the first time it launches. Each can be changed
later in **System Settings › Privacy & Security**.

| Permission | Why | Where to grant it |
|---|---|---|
| **Microphone** | To transcribe what you say ("Me"). | Privacy & Security › Microphone |
| **System audio capture** | To transcribe what the other people say ("Others"). | Privacy & Security › Screen & System Audio Recording › **System Audio Recording Only** (the second list on that pane). The app does not need, and does not ask for, screen recording. |
| **Speech Recognition** | On-device speech-to-text. | Privacy & Security › Speech Recognition |

If you declined a prompt, switch the app on in the pane above, or use
**Settings… › Permissions › Ask Again** from the app's menu. If "Others" never
appears in transcripts, the system-audio permission is the one that is missing.

## Use

1. Launch the app. A waveform-in-a-circle icon appears in the menu bar:
   outlined while idle, **filled while a call is being transcribed**, struck
   through while transcription is stopped.
2. Open **Settings…** from the menu and choose the transcripts folder. (Until
   you choose one, transcripts go to the app's own container, shown in
   Settings.) Pick the language there too. If its speech model is not on your
   Mac, press **Download**: macOS fetches it from Apple once. That download is
   performed by the system and is the only network activity the app can cause.
3. Join a call in any app. Transcription starts within about a second of the
   call app opening the microphone, and stops about three seconds after it
   releases it.
4. **Open Transcripts Window** shows the call in progress as it is spoken, and
   the list of past calls from the transcripts folder. Renaming a call keeps
   the date and time at the front of the file name
   (`2026-12-17_14-03-22 Weekly sync.md`).

Two controls sit in the menu and in the window's toolbar:

- **Mute Me** stops transcribing your side. The microphone is released
  completely and only **Others** is written. It can be switched during a call
  and is remembered.
- **Stop Transcription** ends the current call's transcript and keeps the app
  from starting a new one until you choose **Resume Transcription**. The
  menu-bar icon is struck through while it is stopped. The app always starts
  switched on after a relaunch.

To check your side before a call, open **Settings… › Microphone test**, pick a
microphone and press **Test Microphone**. It shows the input level and what it
hears you say for up to 15 seconds, and saves nothing.

During a call the app records from the microphone the call app has open, not
from the system default. If that microphone delivers no sound, the window says
so and names it.

Things worth knowing:

- Anything that opens a microphone counts as a "call": a meeting app, a browser
  tab, Voice Memos, dictation.
- If a call app keeps the microphone open while you are muted, transcription
  carries on, which is what you want during a call.
- A file is only created once something has been said, so a microphone that is
  opened and closed in silence leaves nothing behind.
- When the call plays through the Mac's own loudspeakers, the microphone hears
  the other people too. To avoid transcribing them twice, the microphone is
  ignored while the call is audible, unless it is clearly louder than the
  echo alone would be, which means you are speaking. The app learns how loud
  the echo is during the first seconds of the call. If the speakers are turned
  up so far that the echo is as loud as your voice, words you speak *over*
  someone else can still be lost. With headphones there is no such limit.

## How it works

| File | Role |
|---|---|
| `MicMonitor.swift` | Listens for `kAudioDevicePropertyDeviceIsRunningSomewhere` on every input device, and reads CoreAudio's per-process `kAudioProcessPropertyIsRunningInput` to tell other apps' use of the microphone from its own. |
| `SystemTap.swift` | System audio through a CoreAudio process tap. |
| `MicInput.swift` | One input device, captured directly with a CoreAudio IOProc. |
| `MicTest.swift` | The microphone test in Settings. |
| `Transcriber.swift` | Two `SpeechAnalyzer` pipelines, microphone choice, echo handling. |
| `TranscriptWriter.swift` | Appends each final line to the call's Markdown file. |
| `Library.swift` | Lists the Markdown files in the transcripts folder and reads them back. |
| `MainView.swift`, `Views.swift` | The window: sidebar of calls, live transcript, stored call. |
| `LocalLiveTranscriptionApp.swift` | Menu-bar item and the start/stop logic. |

## Test plan

See [TESTPLAN.md](TESTPLAN.md) for how to verify auto-start, that no audio file
is ever created, and that no network connection is made.

## Credits and licence

This is a fork of [Acta](https://github.com/joseguzmann/acta) by Jose Guzman,
used under the MIT licence. The system-audio tap, the CoreAudio device helpers,
the echo handling, the transcription pipeline and the main window with its
library come from Acta. This fork removes Acta's Record button, browser-tab
detection, MCP server and corrections dictionary, and adds automatic start and stop, the folder setting,
the Me/Others output format, sandboxing and the Xcode project.

MIT, see [LICENSE](LICENSE).
