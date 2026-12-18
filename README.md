# Local Live Transcription

A macOS menu-bar app that transcribes your calls live, entirely on your Mac.

- **It notices calls and asks.** When any other app starts using the
  microphone, a small window asks whether to transcribe; when the microphone
  is released, it asks whether to stop. Nothing to remember.
- **Or fully automatic, or fully by hand.** Both questions are settings:
  start and stop without asking, or never ask and use Start and Stop from
  the menu-bar icon or the window.
- **Both sides of the call.** Your microphone is labelled **Me**; everything
  the Mac plays is labelled **Others**. Works with any call app.
- **No audio is kept.** Audio exists only as in-memory buffers on its way to
  the speech recogniser. Nothing audio is ever written to disk, temp files
  included.
- **Apple's on-device speech recognition** (`SpeechAnalyzer` with
  `SpeechTranscriber`). English by default; the language is a setting.
- **Live transcript window** that shows the text as it is spoken, as one
  reading column: who spoke and when in the margin, the words beside it,
  words still being recognised in grey. With find, and a level meter per
  channel.
- **Compact view**: a small window that stays above the call app and shows
  only the last few lines.
- **Library of past calls** in the same window. Pick one to read it, search
  it, rename it, copy it as plain text, show it in Finder or move it to the
  Trash.
- **One Markdown file per call**, in a folder you choose, named by date and
  time (`2026-12-17_14-03-22.md`). Text only.
- **Local and free.** No analytics, no accounts, no third-party dependencies.
  Audio never leaves the Mac. As installed, the app makes no network
  connection at all.
- **Optional: let a model name and summarize your calls.** Point the app at
  a server that speaks the OpenAI Chat Completions protocol (Unsloth, LM
  Studio, Ollama, vLLM…) and a call can be renamed from its transcript, and
  summarized into parts you define (decisions, actions, insights…),
  automatically or on a click. That is the only thing that uses the network,
  and only once you set it up.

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

## Install

To build the app and put it in `/Applications` in one step:

```bash
./install.sh
```

The script builds the Release version, quits the app if it is running,
replaces `/Applications/Local Live Transcription.app` and opens the new one.
Run it again after every `git pull` to update. Another folder can be given
as an argument, for example `./install.sh ~/Applications`.

Things to know:

- **Set up signing first** (step 2 under Build). With a team ID in
  `Local.xcconfig`, macOS keeps the permissions you granted across updates.
  Signed ad hoc, every update is a new app to macOS and it asks again.
- **It also installs the key helper's broker**, `run-from-path.sh`, into the
  app's scripts folder; see *Naming calls with a model*.
- **Open at login** is tied to where the app lives. If you turned it on
  while running the app from somewhere else, switch it off and on again in
  Settings after installing.
- **To uninstall**, turn off **Open at login**, quit the app and move it from
  `/Applications` to the Trash. Your transcripts stay in the folder you chose.
  Settings live in `~/Library/Containers/io.github.denizhoxha.LocalLiveTranscription`.

The project file is generated from `project.yml` with
[XcodeGen](https://github.com/yonaskolb/XcodeGen) and committed, so XcodeGen is
only needed if you change `project.yml`.

## Permissions

The app asks for both the first time it launches. Each can be changed
later in **System Settings › Privacy & Security**.

| Permission | Why | Where to grant it |
|---|---|---|
| **Microphone** | To transcribe what you say ("Me"). | Privacy & Security › Microphone |
| **System audio capture** | To transcribe what the other people say ("Others"). | Privacy & Security › Screen & System Audio Recording › **System Audio Recording Only** (the second list on that pane). The app does not need, and does not ask for, screen recording. |

The app does not ask for **Speech Recognition**. That permission, with its
"speech data will be sent to Apple" wording, belongs to Apple's older
recogniser; the on-device one used here works without it.

If you declined a prompt, switch the app on in the pane above, or use
**Settings… › General › Permissions › Ask Again** from the app's menu. If "Others" never
appears in transcripts, the system-audio permission is the one that is missing.

## Use

1. Launch the app. A waveform-in-a-circle icon appears in the menu bar:
   outlined while idle, **filled while transcribing**.
2. Open **Settings…** from the menu and choose the transcripts folder. (Until
   you choose one, transcripts go to the app's own container, shown in
   Settings.) Pick the language there too. If its speech model is not on your
   Mac, press **Download**: macOS fetches it from Apple once. That download is
   performed by the system, not by the app.
3. Join a call in any app and choose **Start Transcription** from the menu
   (or **Start** in the window, ⇧⌘R).

   You do not have to remember: when a call app opens the microphone, a
   small window asks **Start Transcription** or **Not Now**. "Not Now" holds
   for that call, and the question goes away by itself if the call ends
   first. This is the **When a call starts** setting in Settings:

   - **Ask me** (the default) shows that window.
   - **Start automatically** starts transcribing within about a second,
     without asking.
   - **Do nothing** leaves starting to you.

   Start and Stop work by hand in every case.

   If a second app starts a call while a transcript is running (you are
   in one meeting and answer a call in another app), a small window asks
   **New Transcript** or **Keep in This One**. A new transcript closes the
   running file and starts the next one straight away. The **When a second
   app starts a call** setting can also do either without asking. Limits: a
   second call inside the same app looks no different to the app, a call
   that is only ringing has not opened the microphone yet, and while two
   calls overlap their sound is mixed together as **Others**.

   To have the app in the menu bar after every restart, turn on **Open at
   login** in Settings. macOS lists it under System Settings › General ›
   Login Items, where it can be switched off too.

   What happens when the call ends, that is, about three seconds after the
   call app releases the microphone, is the **When the call ends** setting:

   - **Ask me** (the default) shows a small window with **Stop Transcription**
     and **Keep Transcribing**, and a countdown. With no answer
     in that time the transcript is stopped; press **Keep Transcribing** to
     carry on. The countdown is three seconds unless you change **Wait for
     an answer** in Settings (1 to 60 seconds). The question goes away by itself if the call comes back.
   - **Stop automatically** closes the transcript.

   This applies however the transcript was started. If you start one when no
   app is using the microphone, for a video for example, there is no call to
   end and it runs until you press **Stop Transcription**.
4. **Open Transcripts Window** shows the call in progress as it is spoken, and
   the list of past calls from the transcripts folder. Renaming a call keeps
   the date and time at the front of the file name
   (`2026-12-17_14-03-22 Weekly sync.md`).

During a call the window follows the newest words. Scroll up to read back
and it stays where you are; **Jump to latest** returns. The magnifying glass
(⌘F) searches the transcript, live or stored. Lines one person says in a row
are shown as one paragraph; the file still has one line per sentence.

**Show Compact View**, in the menu and in the strip above the live
transcript, opens a small window with the last few lines, Mute Me and Stop.
It stays above other apps, full-screen ones included, does not take the
keyboard from the call, and remembers where you put it.

**Mute Me**, in the menu and the window, stops transcribing your
side. The microphone is released completely and only **Others** is written. It
can be switched during a call and is remembered.

To check your side before a call, open **Settings… › Microphone › Microphone test**, pick a
microphone and press **Test Microphone**. It shows the input level and what it
hears you say for up to 15 seconds, and saves nothing.

### Naming calls with a model (optional)

A call's file is named by date and time. To get a descriptive name as well,
open **Settings… › Model**:

| Field | What to enter |
|---|---|
| **Base URL** | The server's OpenAI-compatible address, for example `http://localhost:8000/v1`. Empty means no connection. |
| **API key** | Only if the server wants one. It is stored in the macOS keychain. |
| **Model** | A model ID. **Load Available Models** asks the server for its list. |
| **Allow a server on another computer** | Off by default, so only a server on this Mac is accepted. On, any `https` address is. |
| **Name calls automatically when they end** | Renames each finished call. Off by default. |

**Test Connection** sends a one-word question to check URL, key and model.

With a connection set, every stored call also has a **Suggest Name** button
in the transcripts window. Either way the file keeps its date and time and
gets the name added (`2026-12-17_14-03-22 Quarterly budget review.md`); a
name you typed yourself is never replaced automatically.

What is sent: the call's transcript text (the beginning and end of very long
calls), to the server you entered, at the moment a name is asked for. Audio
is never sent, and nothing is sent to anyone else. If the server is on
another computer, the transcript leaves this Mac; that is why it needs the
extra switch.

#### A script that supplies the key

For a key that rotates, or lives in a vault or behind a sign-in command, the
**Key helper** field takes a script instead of a fixed key. It works like
Claude Code's [`apiKeyHelper`](https://code.claude.com/docs/en/settings-reference#apikeyhelper):
the script prints the credential to standard output and nothing else.

It may print the token alone:

```bash
#!/bin/sh
security find-generic-password -s my-model-server -w
```

or JSON with the token and, optionally, the base URL (an addition to what
Claude Code's helper does):

```bash
#!/bin/sh
echo '{"token": "'"$(vault kv get -field=api_key secret/llm)"'", "base_url": "https://llm.example.com/v1"}'
```

To set it up, enter the program in **Settings… › Model › Key helper** the
way you would type it in Terminal, then press **Test Connection**:

```
my-token-tool --json
```

It can be a program on your `PATH`, a full path (`~/bin/get-key.sh`), and it
can take arguments; quotes keep an argument together.

How it behaves:

- The script's token replaces the **API key** field. A base URL from the
  script replaces the **Base URL** field; without one, the field is used.
- The result is reused for five minutes, then the script runs again. It also
  runs again when the server answers 401 or 403, and the request is retried
  once.
- The token is sent as both `Authorization: Bearer` and `x-api-key`.
- If the script fails, takes more than 20 seconds, prints nothing, or prints
  anything besides the token or the JSON, no request is sent and the error
  is shown.

##### How the program gets run

The app is sandboxed, and macOS lets a sandboxed app run outside programs
only through a script in one folder,
`~/Library/Application Scripts/io.github.denizhoxha.LocalLiveTranscription`,
which the app itself cannot write to. `./install.sh` puts a small broker
there, `run-from-path.sh`. The broker takes on the `PATH` of your login shell
(scripts started by an app otherwise get a bare one) and runs the program you
named. If the program is not found, the error says so.

Be aware of what this allows: with the broker installed, the Key helper
field can run any program you can run, with any arguments and your user
rights. Delete `run-from-path.sh` from that folder to take the ability away;
the field then only runs scripts you place in the folder yourself
(**Open Scripts Folder**), by file name.

Everything the microphone hears is written as **Me**, including a voice in
another room or a television next door. To keep those out, raise **Settings… ›
Microphone › Microphone sensitivity**. Sound quieter than the line on the level bar is
ignored. Run the microphone test to place the line: your voice should go past
it, the background should stay under it. Set too high, your own quiet words
are dropped. It is off by default.

During a call the app records from the microphone the call app has open, not
from the system default. If that microphone delivers no sound, the window says
so and names it.

With more than one headset, or when the automatic choice is wrong, pick the
microphone yourself in **Settings… › Microphone › Use for Me**. That one is
used whenever it is connected; while it is not, the automatic choice applies.
Hovering over the **Me** level meter during a call shows which microphone is
in use.

Two things about headsets:

- **Muted in the call usually means silent here too.** Many headsets (Jabra,
  Poly and others) switch their microphone off in hardware when the call app
  mutes you. The app then hears nothing and says "No sound from the
  microphone". That is expected, and it ends when you unmute.
- **The voice need not be on the first channel.** Some headsets and audio
  interfaces deliver it on a second channel or in a second stream. The app
  listens to whichever channel carries sound.

Things worth knowing:

- With automatic start, anything that opens a microphone counts as a "call":
  a meeting app, a browser tab, Voice Memos, dictation. If a call app keeps
  the microphone open while you are muted there, transcription carries on.
- A file is only created once something has been said, so a microphone that is
  opened and closed in silence leaves nothing behind.
- When the call plays through the Mac's own loudspeakers, the microphone hears
  the other people too. To avoid transcribing them twice, the microphone is
  ignored while the call is audible, unless it is clearly louder than the
  echo alone would be, which means you are speaking. The app learns how loud
  the echo is during the first seconds of the call. If the speakers are turned
  up so far that the echo is as loud as your voice, words you speak *over*
  someone else can still be lost. With headphones there is no such limit.

### Summaries (optional)

With a model connection set, every stored call has a **Summary** tab beside
its transcript. **Summarize** sends the transcript to the model and shows the
answer in parts: for example Overview, Decisions, Actions, Insights and Open
questions.

- A time in front of a point is a link to that moment in the transcript.
- Actions have a tick box and say whose they are, **Me** or **Others**. The
  app cannot tell the other people apart, so neither can the summary.
- **Summarize Again** replaces the summary, with the same profile or another.

Which parts a summary has is a **profile**. **Settings… › Profiles** comes
with four (Team meeting, Customer call, 1:1, Interview); change them or add
your own:

| Field | What it does |
|---|---|
| **Name** | What the profile is called in the Summary tab. |
| **Use unless I pick another** | Makes it the profile used first, and for automatic summaries. |
| **Parts, in order** | The headings of the summary. Add, remove and reorder them. |
| **Instructions for the model** | Optional. How to write: length, what to note exactly, what to leave out. |
| **Summary language** | Empty means the language of the call. |
| **Summarize when the call ends** | Summarizes each finished call with the profile in use. Off by default. |

A summary is stored beside the transcript as a second Markdown file with the
same name (`2026-12-17_14-03-22 Weekly sync.summary.md`). It moves with the
transcript when the call is renamed and goes to the Trash with it.

What is sent is the same as for naming: the transcript text with its times
(the beginning and end of very long calls) and the profile's parts and
instructions, to the server you entered, when a summary is asked for. A
summary is written by a model and can be wrong or leave things out; the
transcript is the record.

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
| `ModelConnection.swift` | The optional model connection that suggests call names. The only network code. |
| `KeyHelper.swift` | Runs the user's key helper script and reads the token (and base URL) it prints. |
| `Scripts/run-from-path.sh` | Optional broker for the key helper: runs a program found on your PATH. |
| `MainView.swift`, `Views.swift` | The window: sidebar of calls, live transcript, stored call. |
| `LocalLiveTranscriptionApp.swift` | Menu-bar item and the start/stop logic, manual and automatic. |

## Test plan

See [TESTPLAN.md](TESTPLAN.md) for how to verify starting and stopping, that no audio file
is ever created, and that no network connection is made unless a model
connection is set up.

## Credits and licence

This is a fork of [Acta](https://github.com/joseguzmann/acta) by Jose Guzman,
used under the MIT licence. The system-audio tap, the CoreAudio device helpers,
the echo handling, the transcription pipeline and the main window with its
library come from Acta. This fork removes Acta's browser-tab
detection, MCP server and corrections dictionary, and adds automatic start and stop, the folder setting,
the Me/Others output format, sandboxing and the Xcode project.

MIT, see [LICENSE](LICENSE).
