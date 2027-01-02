# Sourced by os/netbsd/nano68k/full-root.sh (EXTRA) in /r: adds X and the programs of the 138K card to the complete
# installation. Called by card138.sh. /sets: the official sets; /x: Xnano, xpicture, xgray, xspeed, xtext; /t: the test
# programs regress, swap and fptest; /here: this directory; /port: ../nano68k.
tar xzpf /sets/xbase.tgz
tar xzpf /sets/xfont.tgz
tar xzpf /sets/xcontrib.tgz ./usr/X11R6/bin/xcalc ./usr/X11R6/lib/X11/app-defaults/XCalc
for f in Xnano xpicture xgray xspeed xtext; do install -m 755 /x/$f usr/X11R6/bin/$f; done
install -m 644 /here/twmrc /here/session.sh etc/
install -m 755 /t/regress /t/swap /t/fptest /port/m138k-sdtest.sh /port/m138k-swapload.sh root/
# Every shared library that a program or library names must be here.
for f in usr/X11R6/bin/* usr/X11R6/lib/lib* usr/lib/lib* bin/* sbin/* usr/bin/*; do
  { /usr/nb/tools/bin/m68k--netbsdelf-objdump -p "$f" 2>/dev/null || true; } | awk '$1=="NEEDED"{print $2}' | while read -r l; do
    [ -e "usr/lib/$l" ] || [ -e "usr/X11R6/lib/$l" ] || { echo "$f needs $l" >&2; exit 1; }; done
done
