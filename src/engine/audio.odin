// engine/audio — a tiny 2D one-shot sound player over raylib's audio device.
//
// Sounds are loaded once by path and cached; each cached sound owns a small ring of raylib
// aliases so rapid shots overlap instead of cutting each other off. `audio_play_at` adds a
// simple distance falloff against the listener position (the active camera), which is all a
// 2D mixer can do. Every call is a no-op when no audio device is available (headless runs).
package engine

import rl "vendor:raylib"
import "core:fmt"
import "core:strings"

@(private)
SOUND_ALIASES :: 4

@(private)
Sound_Entry :: struct {
	base:    rl.Sound,
	aliases: [SOUND_ALIASES]rl.Sound,
	count:   int,
	next:    int,
	ok:      bool,
}

@(private)
audio_state: struct {
	ok:       bool,
	listener: rl.Vector3,
	sounds:   map[string]Sound_Entry,
}

// audio_init opens the audio device. Returns false when there is none (headless/xvfb).
audio_init :: proc() -> bool {
	if !rl.IsAudioDeviceReady() {
		rl.InitAudioDevice()
	}
	audio_state.ok = rl.IsAudioDeviceReady()
	audio_state.sounds = make(map[string]Sound_Entry)
	return audio_state.ok
}

audio_ready :: proc() -> bool {
	return audio_state.ok
}

// audio_set_listener is the ear position (camera) for distance falloff. Once per frame.
audio_set_listener :: proc(pos: rl.Vector3) {
	audio_state.listener = pos
}

@(private)
audio_entry :: proc(path: string) -> (e: Sound_Entry, found: bool) {
	if !audio_state.ok || len(path) == 0 {
		return
	}
	if e, found = audio_state.sounds[path]; found {
		return
	}
	base := rl.LoadSound(fmt.ctprintf("%s", path))
	if !rl.IsSoundReady(base) {
		// remember the failure so we do not retry the file every shot
		audio_state.sounds[strings.clone(path)] = Sound_Entry{ok = false}
		return Sound_Entry{ok = false}, true
	}
	e = Sound_Entry{base = base, ok = true}
	for i in 0 ..< SOUND_ALIASES {
		e.aliases[i] = rl.LoadSoundAlias(base)
		if rl.IsSoundReady(e.aliases[i]) {
			e.count += 1
		}
	}
	audio_state.sounds[strings.clone(path)] = e
	found = true
	return
}

// audio_play starts a one-shot at full listener volume.
audio_play :: proc(path: string, volume: f32 = 1.0, pitch: f32 = 1.0) {
	e, ok := audio_entry(path)
	if !ok || !e.ok || e.count == 0 {
		return
	}
	snd := e.aliases[e.next % e.count]
	e.next = (e.next + 1) % e.count
	audio_state.sounds[path] = e
	rl.SetSoundVolume(snd, clamp(volume, 0, 2))
	rl.SetSoundPitch(snd, clamp(pitch, 0.2, 3))
	rl.PlaySound(snd)
}

// audio_play_at plays a one-shot at a world position, attenuated with distance to the listener.
audio_play_at :: proc(path: string, pos: rl.Vector3, volume: f32 = 1.0, pitch: f32 = 1.0, max_range: f32 = 120) {
	if !audio_state.ok {
		return
	}
	d := rl.Vector3Distance(pos, audio_state.listener)
	if d >= max_range {
		return
	}
	att := 1 - d / max_range
	audio_play(path, volume * att * att, pitch)
}

// ---- looping sounds (vehicle engines, ambient) -------------------------------------
// Loops are streaming Music sources keyed by an owner handle. Callers re-arm them every
// frame with audio_loop(key, ...); a loop untouched for a short while stops itself.
@(private)
Loop_Entry :: struct {
	music:   rl.Music,
	loaded:  bool,
	playing: bool,
	volume:  f32,
	pitch:   f32,
	touched: u64,
}

@(private)
loops: map[uintptr]Loop_Entry
@(private)
loop_frame: u64

// audio_loop starts/updates a looping sound owned by `key`.
audio_loop :: proc(key: uintptr, path: string, volume: f32, pitch: f32) {
	if !audio_state.ok || len(path) == 0 { return }
	if loops == nil { loops = make(map[uintptr]Loop_Entry) }
	e, ok := loops[key]
	if !ok {
		m := rl.LoadMusicStream(fmt.ctprintf("%s", path))
		e = Loop_Entry{music = m, loaded = rl.IsMusicReady(m), pitch = 1}
		if !e.loaded {
			loops[key] = e
			return
		}
	}
	e.touched = loop_frame
	rl.SetMusicVolume(e.music, clamp(volume, 0, 1.5))
	rl.SetMusicPitch(e.music, clamp(pitch, 0.3, 3))
	if !e.playing {
		rl.PlayMusicStream(e.music)
		e.playing = true
	}
	loops[key] = e
}

// audio_loop_stop stops and frees a loop immediately.
audio_loop_stop :: proc(key: uintptr) {
	if loops == nil { return }
	if e, ok := loops[key]; ok {
		if e.loaded {
			rl.StopMusicStream(e.music)
			rl.UnloadMusicStream(e.music)
		}
		delete_key(&loops, key)
	}
}

// audio_update pumps the music streams; call once per frame. Stale loops (owners that
// stopped calling audio_loop) are released.
audio_update :: proc() {
	if loops == nil { return }
	loop_frame += 1
	keys := make([dynamic]uintptr, context.temp_allocator)
	for key, _ in loops { append(&keys, key) }
	for key in keys {
		e, ok := loops[key]
		if !ok { continue }
		if loop_frame - e.touched > 15 {
			audio_loop_stop(key)
			continue
		}
		if e.loaded && e.playing { rl.UpdateMusicStream(e.music) }
	}
}

audio_shutdown :: proc() {
	if loops != nil {
		for _, e in loops {
			if e.loaded {
				rl.StopMusicStream(e.music)
				rl.UnloadMusicStream(e.music)
			}
		}
		delete(loops)
		loops = nil
	}
	if audio_state.sounds != nil {
		for _, e in audio_state.sounds {
			if e.ok {
				for i in 0 ..< e.count {
					rl.UnloadSoundAlias(e.aliases[i])
				}
				rl.UnloadSound(e.base)
			}
		}
		delete(audio_state.sounds)
		audio_state.sounds = nil
	}
	if audio_state.ok {
		rl.CloseAudioDevice()
		audio_state.ok = false
	}
}
