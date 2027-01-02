#!/bin/bash
# Runs in the container of build.sh.
set -euo pipefail
t=/tmp/b; mkdir -p $t/root $t/obj $t/inc/X11; cd $t
for s in comp xcomp; do tar xzf /sets/$s.tgz -C root ./usr/include ./usr/lib ./usr/X11R6/lib ./usr/X11R6/include 2>/dev/null || true; done
tar xzf /sets/base.tgz -C root ./usr/lib ./lib 2>/dev/null || true
[ -e root/usr/include/machine ] || ln -s atari root/usr/include/machine	# the sets are those of atari
tar xzf /sets/xbase.tgz -C root ./usr/X11R6/lib
xc=/x/xsrc/xfree/xc; sv=$xc/programs/Xserver; kd=$sv/hw/kdrive; r=$t/root
# Header names as an X source build would install them.
ln -s $xc/include/*.h $t/inc/X11/; ln -s $xc/include/{extensions,fonts} $t/inc/X11/; ln -s $xc/lib/Xau/Xauth.h $xc/lib/xtrans/*.h $t/inc/X11/
for h in $xc/lib/X11/{Xlib,Xutil,Xresource,cursorfont,Xlibint,Xlocale}.h $xc/lib/Xdmcp/*.h; do [ -e "$h" ] && ln -sf $h $t/inc/X11/; done
cc="/usr/nb/tools/bin/m68k--netbsdelf-gcc -O2 -fno-strength-reduce -w -nostdinc -isystem $r/usr/include"
# The compiler says __m68k__; servermd.h looks for __mc68000__.
gen="-D__mc68000__ -DCSRG_BASED -DFUNCPROTO=15 -DNARROWPROTO -DTCPCONN -DUNIXCONN -DBSD44SOCKETS -DHAS_GETIFADDRS -DHAS_STICKY_DIR_BIT -DHAS_FCHOWN
 -DX_LOCALE -DPROJECTROOT=\"/usr/X11R6\" -I$t/inc -I$t/inc/X11 -I$xc/include -I$xc/include/fonts -I$xc/include/extensions"
srv="$gen -DSHAPE -DBIGREQS -DXCMISC -DXTEST -DXTESTEXT1 -DPIXPRIV -DKDRIVESERVER -DDDXOSINIT -DSMART_SCHEDULE -DXFree86Server=0 -UXFree86Server -DXSERV_t -DTRANS_SERVER
 -DNDEBUG -DGCCUSESGAS -DSERVER_LOCK -DNOFONTSERVERACCESS -DFBNOPIXADDR -DFBNO24BIT -DRGB_DB=\"/usr/X11R6/lib/X11/rgb\"
 -DVENDOR_STRING=\"nano68k\" -DVENDOR_RELEASE=1 -DDISPLAYMOTIFWIN -DCOMPILEDDEFAULTFONTPATH=\"built-ins,/usr/X11R6/lib/X11/fonts/misc/,/usr/X11R6/lib/X11/fonts/75dpi/\"
 -include $xc/include/extensions/render.h -I$sv/include -I$sv/mi -I$t/fb -I$sv/os -I$sv/dix -I$sv/Xext -I$sv/miext/shadow -I$sv/miext/layer -I$sv/render -I$sv/randr -I$kd -I$xc/lib/font/include"
fnt="$gen -DFONT_ENCODINGS_DIRECTORY=\"/usr/X11R6/lib/X11/fonts/encodings/encodings.dir\" -DX_GZIP_FONT_COMPRESSION -DPCFFORMAT -DBDFFORMAT -DBUILTIN_FONTS -DFONTCACHE_NO -DNOFONTSERVERACCESS -DXFREE86_FT_NO -I$xc/lib/font/include -I$xc/lib/font/bitmap -I$xc/lib/font/util -I$sv/include"
# The server has no tables for 2 bits per pixel, and no quick text for it (nanotext.c).
mkdir dix kd; cp $sv/dix/{main,dispatch}.c dix/; cp $kd/kaa.c kd/; chmod u+w dix/* kd/*; cp -r $sv/fb fb; patch -s -p1 < /here/server.patch
files() { local d=$1; shift; for f in "$@"; do echo "$d/$f.c"; done; }
{ files $sv/dix atom colormap cursor devices dixutils events extension gc globals glyphcurs grabs property resource swaprep swapreq tables window initatoms dixfonts privates pixmap ffs
  files $sv/os WaitFor access connection io osinit utils auth mitauth decompress xalloc xdmcp
  files $xc/lib/xtrans transport
  files $sv/mi cbrt mivaltree mipolyseg mipolyrect mipoly mipolycon mipolygen mipolyutil mifillrct miwideline mispans miarc mizerarc mifillarc miwindow micursor miregion mipolytext mibitblt mipolypnt mipushpxl miexpose miglblt mizerline mizerclip mifpolycon midash mibstore mibank miinitext mieq mipointer misprite midispcur miscrinit miclipn migc micmap mioverlay
  files $t/fb fballpriv fbarc fbbits fbblt fbbltone fbbstore fbcmap fbcopy fbfill fbfillrect fbfillsp fbgc fbgetsp fbglyph fbimage fbline fboverlay fbpixmap fbpoint fbpush fbscreen fbseg fbsetsp fbsolid fbstipple fbtile fbutil fbwindow fb24_32
  files $sv/Xext shape bigreq xcmisc xtest xtest1di xtest1dd sleepuntil
  files $kd kcmap kcolor kdrive kinfo kinput kmap knoop kasync kmode kcurscol
  files $t/dix main dispatch; files $t/kd kaa; files /here nano nanotext; } > srv.txt
{ files $xc/lib/font/bitmap bitmap bitmapfunc bitmaputil bitscale fontink pcfread bdfread bdfutils
  files $xc/lib/font/fontfile bitsource bufio decompress defaults dirfile fileio filewr fontdir fontfile fontscale gunzip register renderers fontenc fontencc encparse
  files $xc/lib/font/util atom fontaccel fontnames fontutil fontxlfd format miscutil patcache private utilbitmap
  files $xc/lib/font/builtins dir file fonts fpe render; } > fnt.txt
comp() { # LIST PREFIX FLAGS
  local list=$1 pre=$2; shift 2
  export CMD="$cc $*"
  xargs -P "$(nproc)" -I{} sh -c 'o=obj/'$pre'$(basename $(dirname {}))_$(basename {} .c).o; $CMD -c {} -o $o 2>$o.log || { echo "== {}"; head -${ERRLINES:-6} $o.log; exit 1; }' < $list
}
bad=0
comp srv.txt s_ -I/port $srv || bad=1; comp fnt.txt f_ $fnt || bad=1
[ $bad = 0 ] || exit 1
ld="/usr/nb/tools/bin/m68k--netbsdelf-gcc -nostdlib"
crt="$r/usr/lib/crt0.o $r/usr/lib/crtbegin.o"; end="-L$r/usr/lib $r/usr/lib/libm.a $r/usr/lib/libcrypt.a $r/usr/lib/libc.a $r/usr/lib/libm68k.a $r/usr/lib/libgcc.a $r/usr/lib/libc.a $r/usr/lib/crtend.o"
# The font code has stand-ins for functions of the server, so it must be a library.
/usr/nb/tools/bin/m68k--netbsdelf-ar cr libfont.a obj/f_*.o; /usr/nb/tools/bin/m68k--netbsdelf-ranlib libfont.a
$ld -static -o /out/Xnano $crt obj/s_*.o libfont.a $r/usr/X11R6/lib/libXau.a $r/usr/X11R6/lib/libXdmcp.a $r/usr/lib/libz.a $end
/usr/nb/tools/bin/m68k--netbsdelf-size /out/Xnano; /usr/nb/tools/bin/m68k--netbsdelf-strip /out/Xnano
# The test client, with the official libraries.
xl=$r/usr/X11R6
$cc -I$xl/include -c /here/xpicture.c -o xpicture.o
$ld -static -o /out/xpicture $crt xpicture.o $xl/lib/libX11.a $end
/usr/nb/tools/bin/m68k--netbsdelf-strip /out/xpicture
