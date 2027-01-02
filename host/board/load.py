# Board test: typing and small movements while xgray scrolls. Needs X with twm, and a shell on the serial console.
#   load.py make SECONDS SEED SCRIPT EXPECTED ; nano68k-host --layout us|jp --script SCRIPT > OUTPUT ; load.py check OUTPUT EXPECTED
import random, sys


def make(sec, seed, out, exp):
    r=random.Random(seed); L=['timeout 30s','send ""','send "stty -echo; rm -f /tmp/up /tmp/xg /tmp/k"','sleep 300ms',
     'send "xgray -loop -only scroll >/tmp/xg 2>&1 & G=$!"','timeout 60s','send "until [ -s /tmp/xg ]; do sleep 1; done; echo pr$((1+1))"','wait "pr2"',
     'send "xterm -T load -fn 8x13 -geometry 80x30+30+60 -e sh -c \'echo up >/tmp/up; cat >/tmp/k\' &"','send "until [ -s /tmp/up ]; do sleep 1; done; sleep 3; echo ux$((1+1))"','wait "ux2"',
     'move -900 -900','sleep 100ms','move -900 -900','sleep 300ms','move 150 150','sleep 3s']
    t=0; text=''; col=0; n=0; px=py=0
    while t<sec*1000:
        c=r.choice('abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 .,-;:/')
        if col>=60: c='\n'; col=-1
        col+=1; text+=c; L.append('type "%s"'%c.replace('\n','\\n'))
        g=r.choice([10,40,80,120]); t+=40+g
        for _ in range(r.randrange(3)):
            dx=r.randint(-3,3); dy=r.randint(-3,3)
            if abs(px+dx)>100 or abs(py+dy)>100: dx,dy=-dx,-dy
            px+=dx; py+=dy; L.append('move %d %d'%(dx,dy)); L.append('sleep 10ms'); t+=10
        L.append('sleep %dms'%g); n+=1
    text+='\n'; L+=['type "\\n"','sleep 5s','key ctrl+d','sleep 4s',
     'send "echo; kill $G; echo BEG$((1+1)); cat /tmp/k; echo FIN$((1+1)); cat /tmp/xg; stty echo; echo ld$((1+1))"','timeout 60s','wait "ld2"']
    open(out,'w').write('\n'.join(L)+'\n'); open(exp,'w').write(text); print(n,'keys')


def check(output, expected):
    d = open(output, 'rb').read().replace(b'\r', b'').decode('latin1')
    e = open(expected).read()
    g = d[d.rfind('BEG2\n') + 5:d.rfind('FIN2')]
    print('typed', len(e), 'arrived', len(g), 'same' if e == g else 'DIFFERENT')
    return e != g


if sys.argv[1] == 'make':
    make(int(sys.argv[2]), int(sys.argv[3]), *sys.argv[4:6])
else:
    sys.exit(check(*sys.argv[2:4]))
