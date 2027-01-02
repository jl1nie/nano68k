	move.l	4(%sp),%a5
	lea	stk(%pc),%sp
	move.l	#0x4000,-(%sp)
	move.l	%a5,-(%sp)
	clr.w	-(%sp)
	move.w	#0x4a,-(%sp)
	trap	#1
	lea	12(%sp),%sp
	clr.l	-(%sp)
	pea	cmd(%pc)
	pea	fn(%pc)
	clr.w	-(%sp)
	move.w	#0x4b,-(%sp)
	trap	#1
1:	bra	1b
fn:	.asciz	"C:\\LOADBSD.TTP"
	.even
cmd:	.include "args.inc"
	.even
	.space	2048
stk:	.long 0
