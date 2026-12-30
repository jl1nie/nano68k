# 32-bit host: gcc 2.95 does not know x86_64.
FROM i386/debian:bookworm
RUN apt-get update -qq && apt-get install -y -qq --no-install-recommends build-essential bison flex zlib1g-dev libncurses-dev groff-base texinfo file m4 >/dev/null
ENTRYPOINT ["linux32"]
