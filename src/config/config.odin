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
PLAYER_GRAVITY       :: sim.MOVE_GRAVITY
PLAYER_JUMP_SPEED    :: sim.MOVE_JUMP_SPEED
PLAYER_TURN_RATE     :: f32(18.0) // 1/s, how fast the body follows the camera
PLAYER_AIM_TURN_RATE :: f32(40.0)
PLAYER_JUMP_BUFFER   :: f32(0.12) // a jump pressed this long before landing still counts
PLAYER_MODEL_YAW     :: f32(0.0)  // constant offset if the source model faces the "wrong" way
PLAYER_SCALE         :: f32(1.0)  // model is already ~1.73 units tall

// ---- animation (clip lengths and strides live in game/player/anim.odin) -----
ANIM_HALF_LIFE    :: f32(0.045) // transitions: the visible offset halves this often (s)
ANIM_RUN_BLEND_LO :: f32(1.8)   // m/s: pure walk clip below, pure run clip above HI
ANIM_RUN_BLEND_HI :: f32(5.4)
ANIM_STOP_TIME    :: f32(0.55)  // run_stop playback; any new input cuts it short
ANIM_STOP_AMOUNT  :: f32(0.60)  // 0 = just stand, 1 = the full mocap lunge
ACTION_PUNCH_RATE  :: f32(1.35)
ACTION_IMPACT_RATE :: f32(1.3)

// ---- feet -------------------------------------------------------------------
ANKLE_HEIGHT      :: f32(0.112) // ankle joint above the sole
FOOT_STEP_DIST    :: f32(0.10)  // standing: re-place a foot this far from its spot (m)
FOOT_STEP_YAW     :: f32(0.55)  // ... or this far turned (rad)
FOOT_RELEASE_RATE :: f32(16.0)
FOOT_CATCH_UP     :: f32(0.09)
FOOT_CLEARANCE    :: f32(0.035) // a swinging foot stays this far off the ground
CROUCH_DROP       :: f32(0.27)
CROUCH_LEAN       :: f32(0.40)

// ---- weapon handling (holds live in game/player/weapon.odin) ----------------
GRIP_BLEND_TIME        :: f32(0.18)
WEAPON_RAISE_RATE      :: f32(20.0) // to the shoulder / sights
WEAPON_FIRE_RAISE_RATE :: f32(38.0) // a hip shot snaps up faster
WEAPON_LOWER_RATE      :: f32(8.0)
WEAPON_RAISE_HOLD      :: f32(0.9)  // stays up this long after a hip shot
WEAPON_FIRE_INTERVAL   :: f32(0.10)
WEAPON_RELOAD_TIME     :: f32(1.9)
WEAPON_RECOIL_KICK     :: f32(3.0)
WEAPON_KICK_BACK       :: f32(0.55) // metres the gun jumps back per unit of kick
WEAPON_KICK_RISE       :: f32(0.35) // radians the muzzle rises per unit of kick
WEAPON_SWAP_TIME       :: f32(0.50)

// ---- shooting (each gun's numbers: tools/build_items.py) --------------------
RECOIL_SNAP       :: f32(30.0) // 1/s: how fast a kick reaches the view
RECOIL_SETTLE     :: f32(7.0)  // 1/s: how fast the small settling part comes back
RECOIL_FIRST      :: f32(0.60) // strength of the first shot of a spray ...
RECOIL_RESET      :: f32(0.25) // ... which counts as a new spray after this pause (s)
RECOIL_CROUCH     :: f32(0.82)
RECOIL_PRONE      :: f32(0.55)
SPREAD_SIGHTS     :: f32(0.125) // share of the shoulder-aim spread left when using the sights
SPREAD_MOVE       :: f32(0.35)  // extra spread per m/s, as a share
SPREAD_AIR        :: f32(2.5)
SWAY_MOVE         :: f32(0.5)
BREATH_TIME       :: f32(5.0)   // seconds of held breath
BREATH_SWAY       :: f32(0.12)
BREATH_ZOOM       :: f32(1.18)
BULLET_GRAVITY    :: f32(9.81)
ZERO_STEP         :: f32(100)
ZERO_MAX          :: f32(1000)
LEAN_OFFSET       :: f32(0.34) // camera shift when peeking (m)
CLAVICLE_GIVE          :: f32(0.06) // how far a shoulder may slide toward the grip (m)

// ---- third-person camera ---------------------------------------------------
// PUBG's third-person view is a fixed 80 degrees horizontal; these are vertical at 16:9.
CAM_FOV           :: f32(50.5)
CAM_AIM_FOV       :: f32(38.0)
CAM_SIGHTS_FOV    :: f32(40.0)
CAM_DISTANCE      :: f32(2.9)
CAM_AIM_DISTANCE  :: f32(1.20)
CAM_SIDE          :: f32(0.48) // over the right shoulder
CAM_AIM_SIDE      :: f32(0.44)
CAM_HEIGHT        :: f32(1.58) // look-at height above the player's feet
CAM_CROUCH_HEIGHT :: f32(1.12)
CAM_PRONE_HEIGHT  :: f32(0.55)
CAM_SENSITIVITY   :: f32(0.0025)
CAM_PITCH_MIN     :: f32(-1.10)
CAM_PITCH_MAX     :: f32(1.25)
CAM_START_PITCH   :: f32(0.12)
CAM_HEIGHT_RATE   :: f32(14.0) // only height is smoothed; sideways the camera is rigid
CAM_AIM_RATE      :: f32(17.0)
AIM_TAP_TIME      :: f32(0.20) // right mouse: shorter = sights, longer = shoulder aim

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
