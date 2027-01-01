# Sourced in the test sessions, as /etc/session.sh on the card.
PATH=$PATH:/usr/X11R6/bin; DISPLAY=:0; export PATH DISPLAY
mount -u / && swapctl -A
# The direction of the display, 0 to 2, if the card has it in /etc/turn.
[ ! -f /etc/turn ] || /sbin/fbturn "$(cat /etc/turn)"
ready() {
	i=0
	until xprop -root >/dev/null 2>/tmp/ready; do
		i=$(($i+1)); [ $i -lt 40 ] || { echo "FAILED: no X server"; cat /tmp/ready; return 1; }
		sleep 1
	done
}
lines() {
	i=0
	while [ $i -lt 60 ]; do
		echo "$i $1 abcdefghijklmnopqrstuvwxyz ABCDEFGHIJKLMNOPQRSTUVWXYZ"
		i=$(($i+1))
	done
	echo $1$((1+1))
}
