# Third-party notices

The file readers in `Sources/CBCore` are written in Swift for this app. They port work under the MIT license from:

- cbvault, Copyright (c) 2026 cbvault Contributors
- oschess-cb-bridge (https://github.com/asavis/oschess-cb-bridge), Copyright (c) 2026 the oschess-cb-bridge contributors, through cbvault
- asdfjkl/cbh2pgn (https://github.com/asdfjkl/cbh2pgn): the move tables

MIT License

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

This app is not made or endorsed by ChessBase GmbH.

## Classic chess pieces

The "Classic" and "Wood" piece drawings are by Colin M. L. Burnett, used under the BSD licence:

Copyright (c) Colin M. L. Burnett. All rights reserved.

Redistribution and use in source and binary forms, with or without modification, are permitted provided that the following conditions are met:

1. Redistributions of source code must retain the above copyright notice, this list of conditions and the following disclaimer.
2. Redistributions in binary form must reproduce the above copyright notice, this list of conditions and the following disclaimer in the documentation and/or other materials provided with the distribution.
3. Neither the name of the author nor the names of its contributors may be used to endorse or promote products derived from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE AUTHOR "AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE AUTHOR BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

## Chess engines

No engine is part of the Mac app. The Windows app comes with the unchanged Stockfish 19 program, a separate program under GPL-3.0; its licence text lies beside it and its source code is at https://github.com/official-stockfish/Stockfish/tree/sf_19. Get Engines downloads them from their authors' own release pages, under their own licences:

- Stockfish, GPL-3.0: https://github.com/official-stockfish/Stockfish
- Reckless, AGPL-3.0: https://github.com/codedeliveryservice/Reckless
- PlentyChess, GPL-3.0: https://github.com/Yoshie2000/PlentyChess
- Viridithas, AGPL-3.0: https://github.com/cosmobobak/viridithas
- Stormphrax, GPL-3.0: https://github.com/Ciekce/Stormphrax

## Parts of the Windows app

- Electron, MIT, with Chromium and Node.js: https://github.com/electron/electron. Its licences are in LICENSE.electron.txt and LICENSES.chromium.html in the app's folder.
- FFmpeg 8.1, LGPL-3.0, as unchanged separate programs and libraries built by https://github.com/BtbN/FFmpeg-Builds; source code at https://github.com/FFmpeg/FFmpeg/tree/release/8.1.
- The Swift runtime and Foundation, Apache-2.0 with runtime library exception: https://github.com/swiftlang.

## Online data

The opening explorer, cloud evaluations, tablebases and Lichess games come from lichess.org. Chess.com games come from Chess.com's public data service. This app is not made or endorsed by either.

Cloud analysis also comes from the Chess Cloud Database, chessdb.cn. The built-in openings book is counted from the games of The Week in Chess. Tournament games come from The Week in Chess by Mark Crowther, theweekinchess.com. Lumbra's Gigabase, lumbrasgigabase.com, is downloaded by the user under CC BY-NC 4.0. Ratings and rating history come from FIDE, ratings.fide.com. Player photos come from Wikimedia Commons, found through Wikidata, and are shown with their author and licence. None of these is included in the app, and none of them made or endorses it.

## Opening names

`openings.tsv` comes from the lichess-org/chess-openings project, which puts it in the public domain (CC0 1.0).

## Endgame tables

Reading Syzygy tables uses Fathom (https://github.com/jdart1/Fathom), under the MIT License. The tables come from tablebase.lichess.ovh when you ask for them; they are the work of Ronald de Man.

The MIT License (MIT)

Copyright (c) 2013-2018 Ronald de Man
Copyright (c) 2015 basil00
Copyright (c) 2016-2025 by Jon Dart

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

