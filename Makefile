# ceto — an island, an ocean, a knight, and room to grow.
ODIN          ?= odin
OUT           ?= ceto
SRC           := src
RAYLIB_SHARED ?= true
BLENDER       ?= blender

.PHONY: run-cove cove seatest seanet items guntest nettest all build run shot island markers palette world world-export testbed run-testbed animbed animtest animwatch server docker-build docker-run docker-ip plymouth run-plymouth kb3d clean

all: build

build:
	$(ODIN) build $(SRC) -out:$(OUT) -define:RAYLIB_SHARED=$(RAYLIB_SHARED)

run: build
	./$(OUT)

# Run the testbed level (flat plane + ramps/stairs/platform + flag).
run-testbed: build
	CETO_LEVEL=testbed ./$(OUT)

# The ocean level. [ and ] change the weather.
run-cove: build
	CETO_LEVEL=cove ./$(OUT)

# Rebuild that level, its props and the water textures (needs numpy and pillow).
cove:
	python3 tools/build_cove.py

# Plymouth Island: 32 km² sea + a New-Jersey-shaped island dressed with the KitBash3D
# treasure-island kit. Builds terrain + manifest, then the authoring .blend.
plymouth:
	python3 tools/build_plymouth.py
	$(BLENDER) -b --python tools/blender/build_plymouth_blend.py

run-plymouth: build
	CETO_LEVEL=plymouth ./$(OUT)

# KitBash3D Treasure-Island kit + rock kit -> prop prefabs, then refresh the palette.
kb3d:
	python3 tools/extract_kb3d.py
	$(MAKE) palette

# Waves, clock and floating bodies, without a window.
seatest:
	$(ODIN) run src/seatest -out:ceto-seatest -o:speed

# Two clients in the same sea; needs ./ceto-server cove running.
seanet: animbed
	./ceto-animbed --sea 127.0.0.1:27015

# Score scripted movement sequences with the real player code; fails on a regression.
# Needs a display (the window stays hidden); headless: xvfb-run -a make animtest
animbed:
	$(ODIN) build src/animbed -out:ceto-animbed -define:RAYLIB_SHARED=$(RAYLIB_SHARED) -o:speed

animtest: animbed
	./ceto-animbed

# Recoil and rate of fire of every gun, then the inventory rules.
guntest: animbed
	./ceto-animbed --guns

# Two complete clients against a server that is already running (./ceto-server testbed).
nettest: animbed
	./ceto-animbed --net 127.0.0.1:27015

# Rebuild attachments, gear and ammo, and write the gun balance table into the gun sidecars.
items:
	python3 tools/build_items.py

animwatch: animbed
	./ceto-animbed --watch

# Regenerate the testbed terrain + flag prefabs (headless Blender).
testbed:
	$(BLENDER) -b --python tools/blender/build_flag.py
	$(BLENDER) -b --python tools/blender/build_testbed.py

# Headless-friendly: render a moment to shot.png, then exit.
shot: build
	CETO_SHOT=shot.png ./$(OUT)

# Re-author the island prefab from the Blender export script (headless).
island:
	$(BLENDER) -b --python tools/blender/build_island.py

# Generate editor marker prefabs (spawn.player capsule).
markers:
	$(BLENDER) -b --python tools/blender/build_markers.py

# Rebuild the palette (asset library) from placeable prefabs.
palette:
	$(BLENDER) -b --python tools/blender/build_palette.py

# Create the world authoring .blend (island floor + Placed collection).
world:
	$(BLENDER) -b --python tools/blender/build_world.py

# Export the open world .blend to its world manifest.
world-export:
	$(BLENDER) -b assets/world/overworld/overworld.blend --python tools/blender/export_world.py

# Build the headless UDP game server binary (pure Odin, no raylib).
server:
	$(ODIN) build src/server -out:ceto-server

# Build + run the server in Docker (gets a bridge IP; also published on host 27015/udp).
docker-build:
	docker build -t ceto-server .

docker-run: docker-build
	docker run -d --name ceto-server -p 27015:27015/udp ceto-server testbed

# Print the running container's local IP (enter this in the game's Join Server screen).
docker-ip:
	docker inspect -f '{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}' ceto-server

clean:
	rm -f $(OUT) ceto-server ceto-animbed ceto-seatest shot*.png
