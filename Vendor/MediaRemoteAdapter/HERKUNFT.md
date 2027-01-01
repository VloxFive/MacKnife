Unverändert aus https://github.com/ungive/mediaremote-adapter, Commit 9e9dcbe4f05e322a35e818c256b3e960c3a74f28 (BSD 3-Clause, siehe LICENSE).
Weggelassen: Testprogramm (bis auf die Datei NowPlayingTest.h, die der Adapter einbindet), CMake-Dateien, Hilfsskripte. `build.sh` übersetzt es und legt es in die App.

Wozu: Seit macOS 15.4 dürfen nur Programme von Apple lesen, was gerade läuft. Das Skript läuft deshalb im Perl von macOS.
