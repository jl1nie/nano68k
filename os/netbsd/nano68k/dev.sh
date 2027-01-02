# Sourced by the root builders: makefs entries for /dev, majors as in conf.c.
spec() {
  echo '. type=dir mode=755 uid=0 gid=0'
  echo 'dev type=dir mode=755 uid=0 gid=0'
  dev() { echo "$1 type=$2 mode=$3 uid=0 gid=0 device=netbsd,$4,$5"; }
  dev console char 600 0 0; dev tty char 666 1 0; dev mem char 640 2 0; dev kmem char 640 2 1
  dev null char 666 2 2; dev zero char 666 2 12; dev drum char 640 3 0; dev tty00 char 600 7 0
  dev klog char 600 6 0; dev stdin char 666 20 0; dev stdout char 666 20 1; dev stderr char 666 20 2
  dev random char 444 34 0; dev urandom char 644 34 1; dev clockctl char 660 35 0
  dev fb0 char 600 9 0
  dev fbview char 600 9 1
  dev input0 char 600 10 0
  for i in 0 1 2 3 4 5 6 7; do dev ttyp$i char 666 4 $i; dev ptyp$i char 666 5 $i; done
  for p in a b c; do n=$(( $(printf %d "'$p") - 97 )); dev ld0$p block 640 2 $n; dev rld0$p char 640 8 $n; done
}
