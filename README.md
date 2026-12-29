# ChessAic Reader

A native Mac app for ChessBase databases, trainers and discs. No Windows, Wine or Whisky needed.

- **Open** `.cbh` and `.pgn` databases where they are, and `.ctg` opening books.
- **Install** `.exe` trainers, `.iso` discs and `.cbv`/`.cbz` archives: drop them on the window, or use Install. EXE files are unpacked, never run.
- **Your games** are saved in *My Games*, in `~/Library/Application Support/ChessAic Reader/Library`.
- **Videos**: Windows Media lessons are converted once (needs `brew install ffmpeg`) and kept in `~/Library/Application Support/ChessAic Reader/Converted Videos`.
- **Engines**: Board window > Home > Create UCI Engine, then pick any Mac UCI engine such as Stockfish.

Download: [ChessAic-Reader.dmg](https://github.com/tapariapurv/chessaic-reader/releases/latest/download/ChessAic-Reader.dmg), then drag the app into Applications. It is not notarized, so the first time use System Settings > Privacy & Security > Open Anyway.
Build: `./build.sh`, or `./build.sh dmg` for the disk image (macOS 26 or later, Xcode command line tools).
Checks: `swift run -c release cbcheck [database.cbh | games.pgn]`

Not supported: online database, player encyclopedia, `.cbf`, `.cbone`, `.cbcloud`, `.2cbh`, and trainers whose files are locked by ChessBase activation.
Landing page: `docs/index.html`.
Format sources and licences: `THIRD_PARTY_NOTICES.md`.
