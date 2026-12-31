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

audio_shutdown :: proc() {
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
