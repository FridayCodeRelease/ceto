// config — global, compile-time tuning for the whole game.
//
// Data only: tunables and palette. No asset paths (those live in the module that owns the
// asset), no world-generation constants (the world is authored in Blender and exported).
package config

import rl "vendor:raylib"
import sim "../sim"

// ---- scale standard --------------------------------------------------------
// 1 unit = 1 metre. Reference points (see docs/CONVENTIONS.md, docs/BLENDER_WORKFLOW.md):
//   knight  ~1.73 units  (about 6 ft)   — the player model, PLAYER_SCALE 1.0
//   trees   ~8-15 units  (25-50 ft)     — imported prop target height 12 units
//   island  ~8000 units  (8 km across)  — build_island.py SIZE

// ---- window / timing -------------------------------------------------------
WINDOW_W     :: 1280
WINDOW_H     :: 720
WINDOW_TITLE :: "ceto"
TARGET_FPS   :: 60

FIXED_DT  :: f32(1.0 / 60.0) // simulation step for gameplay physics
MAX_STEPS :: 5               // clamp catch-up steps per rendered frame
FAR_PLANE :: f32(20000.0)    // metres — see far across an 8 km island

// ---- player ----------------------------------------------------------------
// Speeds are in metres/second, tuned for a 1.73 m knight on an 8 km island.
// Movement tuning lives in the shared sim package (single source of truth for client +
// server); these alias it so gameplay code keeps reading `config.PLAYER_*`.
PLAYER_WALK_SPEED    :: sim.MOVE_WALK_SPEED
PLAYER_RUN_SPEED     :: sim.MOVE_RUN_SPEED
PLAYER_CROUCH_SPEED  :: sim.MOVE_CROUCH_SPEED
PLAYER_PRONE_SPEED   :: sim.MOVE_PRONE_SPEED
PLAYER_ACCEL         :: sim.MOVE_ACCEL
PLAYER_TURN_RATE     :: sim.MOVE_TURN_RATE
PLAYER_GRAVITY       :: sim.MOVE_GRAVITY
PLAYER_JUMP_SPEED    :: sim.MOVE_JUMP_SPEED
PLAYER_GROUND_SNAP   :: sim.MOVE_GROUND_SNAP
PLAYER_MAX_SLOPE_DEG :: sim.MOVE_MAX_SLOPE_DEG
PLAYER_MODEL_YAW   :: f32(0.0) // constant offset if the source model faces the "wrong" way
PLAYER_SCALE       :: f32(1.0) // model is already ~1.73 units tall

// Animation cycle lengths from the actual player.glb (seconds). Drive normalized
// clip phase by integrating dt * cadence / duration: never multiply total elapsed
// time by a changing rate. This also avoids assuming raylib's resample frame rate.
ANIM_DURATION_IDLE   :: f32(4.100) // 60 fps idle.fbx
ANIM_DURATION_WALK   :: f32(0.517) // walking.fbx
ANIM_DURATION_RUN    :: f32(0.367) // standard run.fbx
ANIM_DURATION_JUMP   :: f32(1.083)
ANIM_DURATION_CROUCH_IDLE :: f32(2.0)
ANIM_DURATION_CROUCH_WALK :: f32(29.0 / 30.0)
ANIM_DURATION_PRONE_IDLE  :: f32(2.0)
ANIM_DURATION_PRONE_CRAWL :: f32(37.0 / 30.0)

// Natural ground speeds from root motion or the planted-foot path in the stance clips.
ANIM_REF_WALK_SPEED   :: f32(3.12)
ANIM_REF_RUN_SPEED    :: f32(8.24)
ANIM_REF_CROUCH_SPEED :: f32(0.845)
ANIM_REF_PRONE_SPEED  :: f32(0.314)
ANIM_REF_STRAFE_WALK_SPEED :: f32(3.23)
ANIM_REF_STRAFE_RUN_SPEED  :: f32(8.44)
ANIM_DURATION_STRAFE_WALK  :: f32(0.517)
ANIM_DURATION_STRAFE_RUN   :: f32(0.333)
ANIM_DURATION_IMPACT       :: f32(0.700)
ANIM_DURATION_PUNCH        :: f32(0.850)
ANIM_DURATION_FIRE         :: f32(0.133)
ANIM_DURATION_RELOAD       :: f32(1.650)
ANIM_DURATION_CLIMB_LEDGE  :: f32(2.0) // clip compressed from 3.83 s
// Hysteresis: lateral input beyond this (vs forward) picks a strafe clip.
ANIM_STRAFE_THRESHOLD  :: f32(0.55)
ANIM_BLEND_TIME       :: f32(0.18)
ANIM_STANCE_BLEND_TIME :: f32(0.32)
GRIP_BLEND_TIME       :: f32(0.18)
ANIM_MOVE_ENTER      :: f32(0.45)
ANIM_MOVE_EXIT       :: f32(0.22)
ANIM_CROUCH_ENTER    :: f32(0.16)
ANIM_CROUCH_EXIT     :: f32(0.08)
ANIM_PRONE_ENTER     :: f32(0.07)
ANIM_PRONE_EXIT      :: f32(0.035)
ANIM_RUN_ENTER       :: f32(4.0)
ANIM_RUN_EXIT        :: f32(3.4)

// ---- third-person camera ---------------------------------------------------
CAM_DISTANCE    :: f32(5.0)
CAM_HEIGHT      :: f32(1.5)  // look-at height above the player's feet
CAM_CROUCH_HEIGHT :: f32(1.0)
CAM_PRONE_HEIGHT  :: f32(0.55)
CAM_FOV         :: f32(60.0)
CAM_SENSITIVITY :: f32(0.0032)
CAM_PITCH_MIN   :: f32(-0.55)
CAM_PITCH_MAX   :: f32(1.15)
CAM_START_PITCH :: f32(0.28)
CAM_FOLLOW_LAG  :: f32(14.0) // exponential smoothing toward the focus point

// ---- lighting (directional sun + hemisphere ambient + distance fog) --------
// Values are display-space (no gamma step). Kept in the muted, "PUBG/Arma" register.
SUN_DIR        :: [3]f32{0.35, 0.55, 0.75} // direction TOWARDS the sun (normalised on load)
SUN_COLOR      :: [3]f32{1.12, 1.05, 0.90} // warm sunlight
AMBIENT_SKY    :: [3]f32{0.34, 0.39, 0.47} // cool sky fill from above
AMBIENT_GROUND :: [3]f32{0.17, 0.15, 0.13} // warm bounce from below
FOG_COLOR      :: [3]f32{0.58, 0.68, 0.76} // haze toward the horizon
FOG_DENSITY    :: f32(0.00035)             // exp^2 distance fog (visible depth haze)

// ---- shadows (one directional sun shadow map that follows the player) ------
SHADOW_SIZE     :: 4096        // shadow-map resolution (square)
SHADOW_EXTENT   :: f32(96.0)   // half-size of the sun ortho frustum around the player (m)
SHADOW_DISTANCE :: f32(400.0)  // how far back along sun dir the light camera sits (m)
SHADOW_NEAR     :: f32(1.0)
SHADOW_FAR      :: f32(1000.0)

// ---- palette: muted, high-contrast, "2007 cartridge" -----------------------
C_SKY         :: rl.Color{196, 206, 212, 255} // clear colour = horizon haze
C_SKY_ZENITH  :: rl.Color{96, 126, 164, 255}  // sky gradient top
C_SKY_HORIZON :: rl.Color{196, 206, 212, 255} // sky gradient bottom / horizon
C_SUN_CORE    :: rl.Color{255, 248, 230, 255} // visible sun disc
C_SUN_GLOW    :: rl.Color{255, 240, 200, 70}  // sun halo (outer alpha 0)
C_UI_TEXT   :: rl.Color{236, 240, 244, 255}
C_UI_SHADOW :: rl.Color{12, 18, 24, 200}
