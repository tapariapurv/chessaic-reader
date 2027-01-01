# ChessAic Reader

An app for ChessBase databases, trainers and discs, for Mac and Windows. On a Mac it needs no Windows, Wine or Whisky.

Step by step guides: https://tapariapurv.github.io/chessaic-reader/guides/

- **Open** `.cbh` and `.pgn` databases where they are, and `.ctg` opening books.
- **Install** `.exe` trainers, `.iso` discs and `.cbv`/`.cbz` archives: drop them on the window, or use Install. EXE files are unpacked, never run.
- **Your games** are saved in *My Games*, in `~/Library/Application Support/ChessAic Reader/Library` (Windows: `%APPDATA%\ChessAic Reader\Library`).
- **Videos**: Windows Media lessons are converted once (on a Mac this needs `brew install ffmpeg`; Windows has it built in) and kept in `~/Library/Application Support/ChessAic Reader/Converted Videos`.
- **Engines**: Board window > Analysis > Get Engines installs Stockfish, Reckless, PlentyChess, Viridithas or Stormphrax with one click. Any other Mac UCI engine works through Create UCI Engine.
- **Game Review**: a coach walks you through the game move by move, with an accuracy score and a rating for how each player played that game, every move rated from Brilliant to Blunder, and a grade for the opening, middlegame and endgame, all worked out on your computer.
- **Assistant**: a chat beside the board about the game and other lines, with the engine's lines behind its answers. Use Ollama, LM Studio, your own address, or your own key for Claude, OpenAI, Gemini, Mistral, Grok, DeepSeek, Groq or OpenRouter. On a Mac, Apple's own model works too
- **Simple or advanced**: a simple view with four large buttons, or every tool in a ribbon, each with a guided tour. Find any command with Cmd+K (Windows: Ctrl+K).
- **Practice**: puzzles from your own mistakes, endgames, opponents of a chosen strength, and a page that shows your progress.
- **Ready-made repertoires**: 24 common openings for White and Black to get as databases, edit and train.
- **Folders**: group your databases on the first screen with New Folder. Right-click a database to move it, or drag it onto a folder. The files stay where they are.
- **Database Builder**: collect games by player, opening, year and rating into a new database with a contents page, add your own texts, web pages and videos, and make a DVD of it. The games on the DVD are PGN, which ChessBase opens.
- **Record Video**: film yourself beside the board; moves, comments and arrows are saved in step with the video, in ChessBase's format, and go on the DVD. Texts can link to videos and games.
- **Movable panes**: put the video, notation and engines left, right or below the board, or in a window of their own, and minimize a video while it plays on.
- **Analysis**: Full Analysis of a game with move marks and an evaluation graph, an evaluation bar and best move arrows you can switch on or off, Show Threat, and play against the engine from any position.
- **Openings and endgames**: the Online tab shows master games, cloud evaluations and endgame tablebases from Lichess. It needs the internet, but no account.
- **Offline endgame tables**: get the Syzygy tables for up to 4 pieces (4 MB) or 5 pieces (980 MB) in Get Engines, or choose a folder of your own.
- **Openings book**: built in, made from a year of master games in The Week in Chess. Shows how often each move is played and how it scores, without the internet.
- **My Games**: your saved games are one click away on the first screen.
- **Updates**: the app looks for a new version once a day and installs it when you say so. Check yourself with Check for Updates.
- **Live Book**: master games, everyone's games and cloud analysis for the position on the board, from Lichess and chessdb.cn. Ask the cloud to analyse a new position. No account.
- **Online Database**: up to a million recent tournament games from The Week in Chess, added to every week, with a built-in position index. Add Lumbra's Gigabase or any PGN.
- **Player Encyclopedia**: the FIDE rating list with rating history and photos, a player's openings and results, and a board to prepare against them.
- **Engines on another computer**: lend the engine of a fast computer to a small one, at home, through Tailscale or over SSH.
- **Shared games**: My Games and repertoires stay the same on all your computers, through iCloud Drive, OneDrive, Google Drive, Dropbox or a WebDAV server.
- **Repertoire**: keep your own opening lines for White and Black, find the gaps, print them and train on them.
- **Opening Report, Reference and Find New Move**: what is played in a position in your own databases, by whom, with which plans and results, and where a game left the known path.
- **Player Report**: results, openings, opponents, style, engine-checked errors, and Identify Player for unnamed games.
- **Search** by material, manoeuvre, sacrifice, theme, endgame or similar position.
- **Plans** lists what each side should aim for; **Monte Carlo** plays hundreds of quick engine games from the position. On Macs with Apple Intelligence the plans are also put into words, on your Mac.
- **Databases**: make your own, copy games between them, and download any player's public games from Lichess or Chess.com. Find duplicate games, correct player names, merge games into one, and sort by opening, theme or endgame. A backup is made before a database is changed.

Windows: [ChessAic-Reader-Setup.exe](https://github.com/tapariapurv/chessaic-reader/releases/latest/download/ChessAic-Reader-Setup.exe) for 64-bit Windows 10 or 11. It is not signed, so the first time choose More info > Run anyway. Tested under Wine, not yet on a real Windows PC. Files over about 2 GB do not open, and the Online Database stops at 0.8 GB.
Mac: [ChessAic-Reader.dmg](https://github.com/tapariapurv/chessaic-reader/releases/latest/download/ChessAic-Reader.dmg), then drag the app into Applications. It is not notarized, so the first time use System Settings > Privacy & Security > Open Anyway.
Build: `./build.sh`, or `./build.sh dmg` for the disk image (macOS 26 or later, Xcode command line tools).
Checks: `swift run -c release cbcheck [database.cbh | games.pgn]`

Build for Windows: `windows/package.sh`, on a Mac with Swift's WebAssembly SDK, Node and electron-builder.

Not supported: ChessBase's own online services, uploading your own analysis to a cloud, `.cbf`, `.cbone`, `.cbcloud`, `.2cbh`, and trainers whose files are locked by ChessBase activation.
Landing page: `docs/index.html`.
Format sources and licences: `THIRD_PARTY_NOTICES.md`.
