# ChessAic Reader

A native Mac app for ChessBase databases, trainers and discs. No Windows, Wine or Whisky needed.

- **Open** `.cbh` and `.pgn` databases where they are, and `.ctg` opening books.
- **Install** `.exe` trainers, `.iso` discs and `.cbv`/`.cbz` archives: drop them on the window, or use Install. EXE files are unpacked, never run.
- **Your games** are saved in *My Games*, in `~/Library/Application Support/ChessAic Reader/Library`.
- **Videos**: Windows Media lessons are converted once (needs `brew install ffmpeg`) and kept in `~/Library/Application Support/ChessAic Reader/Converted Videos`.
- **Engines**: Board window > Analysis > Get Engines installs Stockfish, Reckless, PlentyChess, Viridithas or Stormphrax with one click. Any other Mac UCI engine works through Create UCI Engine.
- **Game Review**: an accuracy score for each player, every move rated from Brilliant to Blunder, and notes on the moves that mattered, all worked out on your Mac.
- **Analysis**: Full Analysis of a game with move marks and an evaluation graph, an evaluation bar and best move arrows you can switch on or off, Show Threat, and play against the engine from any position.
- **Openings and endgames**: the Online tab shows master games, cloud evaluations and endgame tablebases from Lichess. It needs the internet, but no account.
- **Databases**: make your own, copy games between them, and download any player's public games from Lichess or Chess.com.

Download: [ChessAic-Reader.dmg](https://github.com/tapariapurv/chessaic-reader/releases/latest/download/ChessAic-Reader.dmg), then drag the app into Applications. It is not notarized, so the first time use System Settings > Privacy & Security > Open Anyway.
Build: `./build.sh`, or `./build.sh dmg` for the disk image (macOS 26 or later, Xcode command line tools).
Checks: `swift run -c release cbcheck [database.cbh | games.pgn]`

Not supported: ChessBase's own online database, player encyclopedia, `.cbf`, `.cbone`, `.cbcloud`, `.2cbh`, and trainers whose files are locked by ChessBase activation.
Landing page: `docs/index.html`.
Format sources and licences: `THIRD_PARTY_NOTICES.md`.
