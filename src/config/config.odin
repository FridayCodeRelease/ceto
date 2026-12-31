// config — global, compile-time tuning for the whole game.
//
// Data only: tunables and palette. No asset paths (those live in the module that owns the
// asset), no world-generation constants (the world is authored in Blender and exported).
package config

import rl "vendor:raylib"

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
PLAYER_WALK_SPEED  :: f32(2.2)
PLAYER_RUN_SPEED   :: f32(6.6)
PLAYER_ACCEL       :: f32(12.0) // horizontal acceleration toward desired velocity
PLAYER_TURN_RATE   :: f32(6.0)  // how fast the character faces its heading (rad/s, exp)
PLAYER_GRAVITY     :: f32(24.0) // ~2.4 g — snappy, game-feel gravity
PLAYER_JUMP_SPEED  :: f32(7.0)  // ~1.0 m apex, ~0.58 s airtime
PLAYER_GROUND_SNAP :: f32(0.5) // max drop that still counts as "on the ground"
PLAYER_MAX_SLOPE_DEG :: f32(40.0) // steepest walkable ground (angle from horizontal)
PLAYER_MODEL_YAW   :: f32(0.0) // constant offset if the source model faces the "wrong" way
PLAYER_SCALE       :: f32(1.0) // model is already ~1.73 units tall

// Animation playback. The Mixamo clips run at 30 fps natural cadence. The clips are
// root-motion-free (baked in place by tools/blender/bake_inplace.py); the game moves the
// object instead. In player_update, playback rate = base_fps * clamp(hspd / ANIM_REF_*_SPEED)
// so leg cadence always matches ground travel (no slow-mo, no foot sliding, no loop snap).
ANIM_FPS_IDLE :: f32(30.0)
ANIM_FPS_WALK :: f32(30.0)
ANIM_FPS_RUN  :: f32(30.0)
ANIM_FPS_JUMP :: f32(30.0)
// Natural ground speeds measured from the clips' (baked-out) root motion, m/s.
ANIM_REF_WALK_SPEED :: f32(1.38)
ANIM_REF_RUN_SPEED  :: f32(3.82)
// Cross-fade time when the animation state changes (idle/walk/run/jump).
ANIM_BLEND_TIME :: f32(0.18)

// ---- third-person camera ---------------------------------------------------
CAM_DISTANCE    :: f32(5.0)
CAM_HEIGHT      :: f32(1.5)  // look-at height above the player's feet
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
