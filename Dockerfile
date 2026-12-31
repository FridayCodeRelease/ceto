# ceto-server — authoritative UDP game server, built and run in one Arch Linux image.
#
#   docker build -t ceto-server .
#   docker run -d --name ceto-server -p 27015:27015/udp ceto-server testbed
#
# The server is pure Odin (no display, no GL); it loads the level's terrain heightmap from
# assets/world/<level>/ and simulates players at 60 Hz.
FROM archlinux:latest

RUN pacman -Syu --noconfirm --needed odin && pacman -Scc --noconfirm

WORKDIR /ceto
COPY src ./src
COPY assets/world ./assets/world

RUN odin build src/server -out:/ceto-server -o:speed

EXPOSE 27015/udp
ENTRYPOINT ["/ceto-server"]
