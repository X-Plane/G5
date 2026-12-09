-- g5_pfd.lua: PFD page, drawn with the 2024-2025 G5 artwork at 1:1.
--
-- Positions are the Plane Maker POS values of the old 3D-panel G5 converted
-- to screen pixels (screen = panel - (7, 1150)); images are centred on them.
-- Animation constants (px per kt / ft / deg, strip key frames) are the old
-- KEY_FRAME values. Vector drawing only where no artwork exists.

local U, G, Sys, cfg
local C
local dual_ylw, gpss_frame

local P = {}

local CX, CY = 160, 120     -- attitude centre (gen_needle POS 167,1270)
local PPD = 3.6             -- px per pitch degree (ArtHori_Words: 36 px / 10 deg)
-- Pitch Display "Expanded" (configuration mode Attitude page; our name for
-- the second option of Pilot's Guide figures 2-5 / 2-6, whose real name is
-- not in the manuals): 5 deg = 37 px, the 5-deg lines labelled
local PPD_EXP = 7.4
local PPK = 4               -- px per knot (60 kt on 240 px)
local PPF = 0.6             -- px per foot (400 ft on 240 px)

function P.init(util, gfx, sys, config)
    U, G, Sys, cfg = util, gfx, sys, config
    C = G.C
    PPD = cfg.pitch_px_per_deg
end

local function expanded() return cfg.pitch_display == "expanded" end

-- px per pitch degree of the Pitch Display: the horizon, the ladder, the
-- unusual-attitude chevrons and the flight director cue all use it
local function ppd() return expanded() and PPD_EXP or PPD end
P.ppd = ppd

local spd_alive = false -- airspeed indication valid (update_speed_alive)
-- the OAT box on the PFD: off with failed air data (Eric 2026-12-09, as figure
-- 1-2 shows only GS under AIRSPEED FAIL); set per frame in P.draw
local oat_on = true
local yoff = 0 -- displacement of the attitude / tapes row (roll scale levels, see ARC_STEP)
local arc_k = 0 -- roll arc radius reduction vs the artwork, px (-7 .. 7, see ARC_STEP)

-- local coordinates: the scissor follows the current translation (see g5_gfx)
local function clip(x0, y0, x1, y1)
    G.clip(x0, y0, x1, y1)
end

local function nav_color(D)
    if D.hsi_src == 2 then return C.magenta end
    return C.green_nav
end
P.nav_color = nav_color

-- The selected receiver's tuned localizer belongs to an ILS (type bit 8 or 32).
-- A localizer-only station (16) or a frequency-fallback localizer (type 0,
-- nothing received) is not. Not gated on the glideslope flag (F4b).
function P.nav_ils(D, rx)
    if rx == nil then
        if D.hsi_src == 1 then rx = 2 else rx = 1 end
    end
    local t = D.nav1_type or 0
    if rx == 2 then t = D.nav2_type or 0 end
    return math.floor(t / 8) % 2 == 1 or math.floor(t / 32) % 2 == 1
end

-- The selected receiver's localizer / glideslope state (F4, issue #5). rx 1 or 2,
-- default: the HSI source's receiver (NAV2 for source 1, else NAV1; GPS callers
-- must test hsi_src themselves). Returns loc, gs_ok:
--   loc   a localizer is tuned (D.navN_loc, Sim.nav_flags)
--   gs_ok a glideslope is usable: the type has the glideslope bit (D.navN_gs)
--         and X-Plane's navN_flag_glideslope (glideslope expected, not received)
--         is down. X-Plane draws a vertical scale for every localizer, so the
--         display_vertical flag says nothing about it.
function P.nav_gs_ok(D, rx)
    if rx == nil then
        if D.hsi_src == 1 then rx = 2 else rx = 1 end
    end
    local loc, gs, flag
    if rx == 2 then
        loc, gs, flag = D.nav2_loc, D.nav2_gs, D.nav2_gs_flag
    else
        loc, gs, flag = D.nav1_loc, D.nav1_gs, D.nav1_gs_flag
    end
    local ok = false
    if gs == true and (flag or 0) == 0 then ok = true end
    return loc == true, ok
end

-- a localizer is tuned on the selected navigator: g5_sim reads it from the
-- receiver's nav type bit mask (LOC / ILS bits), with the frequency
-- 108.10-111.95 MHz (odd tenth) as the fallback when no station is named
-- (Sim.nav_flags). A VOR is not a localizer.
-- Source label, AFCS word and "NO LOC" all use this.
local function loc_tuned(D)
    local loc = P.nav_gs_ok(D)
    return loc
end
P.loc_tuned = loc_tuned

-- a VOR / LOC is tuned on the selected navigator
function P.nav_tuned(D)
    local sta = D.nav1_sta
    if D.hsi_src == 1 then sta = D.nav2_sta end
    return sta == true or loc_tuned(D)
end

-- Source names (Pilot's Guide table 2-1): GPS / VOR / LOC, with the
-- navigator number only when two navigators are configured (nav_count).
local function nav_label(D)
    local two = cfg.nav_count >= 2
    if D.hsi_src == 2 then return two and "GPS1" or "GPS" end
    local n = two and ((D.hsi_src == 1) and "2" or "1") or ""
    if loc_tuned(D) then return "LOC" .. n end
    return "VOR" .. n
end
P.nav_label = nav_label

local function fmt_hdg(v)
    local h = U.round(v) % 360
    if h == 0 then h = 360 end
    return string.format("%03d", h)
end
P.fmt_hdg = fmt_hdg

-----------------------------------------------------------------------------
-- Attitude (ArtHori_BG / _Gradients / _Words / Red_Arrows are gen_needles
-- whose artwork is drawn rotated 90 deg: sky on the left of the bitmap)
-----------------------------------------------------------------------------

-- Pitch ladder: one ArtHori_Ladder cell per 2.5 deg line (k = -36..36, line
-- pitch -2.5 k, cell centre 9 k - 1 px below the horizon on the bitmap). Like
-- the real unit, only lines near the current pitch show: full within
-- LADDER_FULL deg, fading to nothing over the next LADDER_FADE deg. The
-- horizon line (k = 0) always shows.
-- real-unit photo (pitch ~+4): the 20 deg line is already
-- fading while the 10 / 15 deg lines are full
local LADDER_FULL, LADDER_FADE = 12, 5
-- Expanded: a window about as tall in pixels, fitted to figure 2-5 (near 0
-- deg: 7.5 deg full, 10 deg fading; a 7 / 3 window would hide the 10);
-- its own sheet with the 5-deg labels (generated by an offline tool, not
-- included), lines 2.5 x PPD_EXP apart
local LADDER_FULL_EXP, LADDER_FADE_EXP = 8, 3

local function ladder(pitch)
    local full, fade, sheet, step = LADDER_FULL, LADDER_FADE, "ArtHori_Ladder", 2.5 * ppd()
    if expanded() then
        full, fade, sheet, step = LADDER_FULL_EXP, LADDER_FADE_EXP, "ArtHori_Ladder_Exp", 2.5 * PPD_EXP
    end
    local y0 = CY - pitch * ppd()
    local k0 = math.max(-36, math.ceil(-(pitch + full + fade) / 2.5))
    local k1 = math.min(36, math.floor(-(pitch - full - fade) / 2.5))
    if k0 > 0 then k0 = 0 end
    if k1 < 0 then k1 = 0 end
    for k = k0, k1 do
        local a = 1
        if k ~= 0 then
            local d = math.abs(-2.5 * k - pitch)
            a = U.clamp((full + fade - d) / fade, 0, 1)
        end
        if a > 0 then
            G.pic_rot(sheet, CX, y0 - (step * k - 1), 90, G.white_alpha(a), k + 36)
        end
    end
end

-- Unusual-attitude chevrons (Red_Arrows, the ladder's rotated layout): on
-- the art (3.6 px / deg) the sky group starts 181 px above the horizon
-- (~50 deg nose up), the ground group 145 px below (~40 deg nose down).
-- Expanded keeps those pitches: each group (a Red_Arrows_Split cell) moves
-- out by the extra px of its start.
local RED_SKY_DEG, RED_GND_DEG, RED_ART_PPD = 181 / 3.6, 145 / 3.6, 3.6

local function red_arrows(pitch)
    local y = CY - pitch * ppd()
    local extra = ppd() - RED_ART_PPD
    if not expanded() and extra == 0 then
        G.pic_rot("Red_Arrows", CX, y, 90)
        return
    end
    G.pic_rot("Red_Arrows_Split", CX, y + RED_SKY_DEG * extra, 90, nil, 0)
    G.pic_rot("Red_Arrows_Split", CX, y - RED_GND_DEG * extra, 90, nil, 1)
end

-- Roll_Arc_Sheet = the arc and ticks of Roll_Indicator (rows 0..48), one cell
-- per pixel of radius change, 7 px larger .. 7 px smaller (cell arc_k + 7,
-- generated by an offline tool, not included); its centre on screen, and the lowest row of the
-- arc in Roll_Indicator, below which it only holds the aircraft symbol
local ROLL_ARC_CY, ROLL_ARC_BOTTOM = 188, 163
-- the arc line is a circle of radius ~84.4 around (159, 121)
local ARC_X, ARC_Y, ARC_R = 159, 121, 84.4

-- the arc at the current radius (ARC_R - arc_k, same centre)
local function roll_arc()
    G.pic("Roll_Arc_Sheet", 159, ROLL_ARC_CY, nil, arc_k + 7)
end

-- Standard-turn roll reference (Figure 2-1 #26, 3-4): green triangles just outside
-- the arc at the bank angle of a 3 deg/s turn at the current TAS, pointing in
-- at the arc like the zero mark. `rot` = rotation of the scale (ground pointer).
-- Std_Turn_Tri sprite (tools/make_pfd_sprites.py, antialiased; was a G.poly):
-- tip 2 px outside the arc, base corners 10 px outside at +-3.4 deg, one cell
-- per arc radius (arc_k + 7); the cell centre is on the radial at r + 6.
local STD_RATE = math.rad(3)
local function std_turn_ref(D, rot)
    -- needs a valid airspeed: with the readout dashed (on the ground, TAS
    -- "___") there are none, as on the real unit; X-Plane's TAS there is wind
    if cfg.std_turn_ref == 0 or D.tas < 30 or not spd_alive then return end
    local b = math.deg(math.atan(D.tas * 0.514444 * STD_RATE / 9.80665))
    local r = ARC_R - arc_k
    G.push()
    G.rotate(CX, CY, rot)
    for s = -1, 1, 2 do
        local a = s * b
        local x, y = G.polar(ARC_X, ARC_Y, r + 6, a)
        G.pic_rot("Std_Turn_Tri", x, y, a, C.green, arc_k + 7)
    end
    G.pop()
end

-- ESP Roll Limit Indicators (Pilot's Guide 3.5.1, figures 3-25 .. 3-28):
-- green double marks across the arc at the configured bank limit while ESP is
-- armed; once roll protection engages they turn yellow and move 15 deg in, to
-- where ESP lets go. Marks: two 3 px lines 4 px apart with a dark edge, from
-- 5 px inside to 11 px outside the arc (the ESP_Roll_Mark sprite). `rot` as
-- std_turn_ref.
-- Arming / disarming animates (real-unit video at 30 fps): 0.25 s after ESP arms (autopilot off) the marks slide up the arc
-- from 15 deg lower while fading in, 0.17 s; when it disarms (autopilot on)
-- they slide back down while fading out, 0.12 s.
local ESP_DELAY_S, ESP_IN_S, ESP_OUT_S, ESP_SLIDE_DEG = 0.25, 0.17, 0.12, 15
local esp_vis, esp_wait = 0, 0
-- pitch engagement chevrons (esp_pitch_chevrons): fade level and the way they
-- point (+1 up, -1 down) while shown. The pitch bit can flicker frame to
-- frame at the engagement limit (the sim showed 2 / 10 / 0): a fade that
-- restarts on every dropped frame never reaches full opacity and the chevrons
-- look pale. So the bit has to stay off for HOLD_S before the fade-out starts
-- (`off` counts that time); the fade-in is short.
local PITCH_FADE = { IN_S = 0.08, OUT_S = 0.2, HOLD_S = 0.35, off = 0 }
local pitch_vis, pitch_dir = 0, 1

-- ESP indications (roll marks, pitch chevrons, MAXSPD / MINSPD, "ESP OFF") need
-- this unit's own attitude valid and aligned: not during ALIGNING / KEEP WINGS
-- LEVEL / ATTITUDE FAIL (the ESP provider ignores this G5 then too, G5.lua
-- att_ok). Another display's heartbeat can still arm ESP.
function P.esp_att_ok(st)
    return st.valid.att and not st.aligning
end

local function esp_anim(dt, D, st)
    local E = P.Esp
    if E ~= nil and not P.esp_att_ok(st) then
        -- gone at once, no fade; they come in afresh when the attitude is valid
        esp_vis, esp_wait, pitch_vis, PITCH_FADE.off = 0, 0, 0, PITCH_FADE.HOLD_S
        return
    end
    if E ~= nil and E.usable() and E.armed then
        esp_wait = esp_wait + dt
        if esp_wait >= ESP_DELAY_S then esp_vis = U.approach(esp_vis, 1, 1 / ESP_IN_S, dt) end
    else
        esp_wait = 0
        esp_vis = U.approach(esp_vis, 0, 1 / ESP_OUT_S, dt)
    end
    local PF = PITCH_FADE
    local usable = E ~= nil and E.usable()
    if usable and E.pitch then
        PF.off = 0
        pitch_vis = U.approach(pitch_vis, 1, 1 / PF.IN_S, dt)
        -- the provider's push direction; without one, against the pitch
        pitch_dir = (E.pitch_dir ~= 0) and E.pitch_dir or ((D and D.pitch or 0) > 0 and -1 or 1)
    else
        PF.off = usable and (PF.off + dt) or PF.HOLD_S    -- no hold when ESP is gone
        if PF.off >= PF.HOLD_S then
            pitch_vis = U.approach(pitch_vis, 0, 1 / PF.OUT_S, dt)
        end
    end
end

-- colours with alpha, 20 steps, cached (XPLMMakeColor is a C call)
local esp_cols = {}
local function esp_col(hexstr, a)
    local k = hexstr .. math.floor(a * 20 + 0.5)
    local c = esp_cols[k]
    if c == nil then
        c = G.hex(hexstr, math.floor(a * 20 + 0.5) / 20)
        esp_cols[k] = c
    end
    return c
end

local function esp_marks(rot)
    local E = P.Esp
    if E == nil or not E.usable() or esp_vis <= 0 then return end
    local v = esp_vis
    local e = 1 - (1 - v) * (1 - v)          -- ease-out into place
    local a0 = (E.armed and E.roll) and (E.roll_limit - 15) or E.roll_limit
    a0 = a0 + (1 - e) * ESP_SLIDE_DEG
    local col = esp_col((E.armed and E.roll) and "E8D820" or "3BBF1A", v)
    local r = ARC_R - arc_k
    G.push()
    G.rotate(CX, CY, rot)
    -- ESP_Roll_Mark (tools/make_pfd_sprites.py, antialiased; were G.line
    -- pairs): across the radial kGGGkGGGk, white lines tinted, black edges;
    -- its centre at r + 3 on the radial
    for s = -1, 1, 2 do
        local a = s * a0
        local x, y = G.polar(ARC_X, ARC_Y, r + 3, a)
        G.pic_rot("ESP_Roll_Mark", x, y, a, col)
    end
    G.pop()
end

-- ESP pitch engagement chevrons (Pilot's Guide Rev M 3.5.2, figure 3-30): two
-- bold yellow chevrons over the pitch ladder once ESP pushes the pitch,
-- pointing the way it pushes the nose (nose low: up, nose high: down). Fixed
-- to the screen like the aircraft symbol (the figure's horizon is tilted, the
-- chevrons are not). Measured on the figure (2 crop px = 1 screen px): each
-- chevron 50 wide and 33 tall, the two 36 apart; pointing up their tips are
-- 22 and -14 px from the attitude centre, pointing down 30.5 and -3 px (the
-- figure shows one frame of each; the real unit may move them).
-- Drawn from ESP_Pitch_Chevrons (tools/make_pfd_sprites.py, antialiased; was
-- G.poly): each chevron two arms, bands 14 px tall at the tip rising 19 px to
-- the ends 25 px out, yellow F2D81E on a thin 55 % black edge (so they read on
-- the sky / ground colours). One cell per direction holds both chevrons at
-- their pixel positions: up centred on CY - 12, down on CY + 30.
local function esp_pitch_chevrons()
    if pitch_vis <= 0 then return end
    local up = pitch_dir > 0
    G.pic("ESP_Pitch_Chevrons", CX, up and CY - 12 or CY + 30, G.white_alpha(pitch_vis), up and 0 or 1)
end

-- "ALIGNING" (ALIGNING.png: yellow letters with a soft dark halo on a
-- transparent box), ~53 px above the horizon. Over the attitude it sits on a
-- dark-blue backing (figure 1-4). On the black KEEP WINGS LEVEL screen
-- (figure 1-5) the figure has no backing: `black` makes the box opaque black
-- there (the dark blue showed on black, user report 2026-11-24).
local align_bg
local function aligning_label(y, black)
    align_bg = align_bg or G.hex("1C2F7A", 0.9)
    G.rect(118, y - 8, 201, y + 8, black and C.black or align_bg)
    G.pic("ALIGNING", 159.5, y)
end

-- the aircraft symbol alone (the symbol rows of Roll_Indicator)
local function aircraft_symbol()
    G.pic("Aimer_1", 159, 111)
    clip(0, 0, 320, ROLL_ARC_BOTTOM)
    G.pic("Roll_Indicator", 159, 154)
    G.unclip()
end

-- No attitude (Pilot's Guide figures 1-5, 1-6): black, the aircraft symbol,
-- and either "ATTITUDE FAIL" on a red X or "ALIGNING / KEEP WINGS LEVEL".
-- No command bars, roll scale, slip or turn rate.
-- ATTITUDE FAIL draws the maroon panel, the aircraft symbol, the red X (8 px,
-- PG figure 1-6: a 12 px horizontal run at 45 deg) and then the text. The
-- symbol is the normal-flight artwork at its normal place (user request
-- 2026-11-24; figure 1-6 shows a thin amber outline, which as vector lines
-- looked poor).
local att_fail_bg
local function no_attitude(st)
    if st.att_state == "fail" then
        att_fail_bg = att_fail_bg or G.hex("3C1410")
        G.rect(88, 40, 230, 200, att_fail_bg)
        aircraft_symbol()
        G.red_x(92, 44, 226, 196, 8)
        local fs = G.rfont("bold", 14)
        G.rstr_c(fs, "ATTITUDE", 159, 178, C.yellow)
        G.rstr_c(fs, "FAIL", 159, 160, C.yellow)
    else
        aircraft_symbol()
        aligning_label(168, true)
        G.rstr_c(G.rfont("bold", 8), "KEEP WINGS LEVEL", 159.5, 148, C.yellow)
    end
end

-- fd_ok = false: no flight director cue (the red "AFCS" flag is up, P.draw)
local function attitude(D, st, fd_ok)
    if st.att_state == "fail" or st.att_state == "kwl" then
        no_attitude(st)
        return
    end
    -- pitch offset (PFD menu "Pitch", 0.1 deg steps): the horizon and ladder
    -- are drawn for pitch - offset; the flight director cue keeps using the
    -- true pitch (its command and the attitude shift together)
    local pitch, roll = D.pitch - (cfg.pitch_offset or 0), D.roll
    local k_px = ppd()   -- Pitch Display scale
    -- keep a sliver of sky / ground at extreme pitch (old AH_Gradient masks)
    local bg = U.clamp(pitch * k_px, -(CY - 14), CY - 14)

    G.push()
    G.rotate(CX, CY, roll)
    G.pic_rot("ArtHori_BG", CX, CY - bg, 90)
    G.pic_rot("ArtHori_Gradients", CX, CY - bg, 90)
    ladder(pitch)
    red_arrows(pitch)
    G.pop()
    esp_pitch_chevrons()

    -- flight director: commands limited to pitch -15..+20, roll 30 (3.3.3)
    local dual = cfg.fd_cue == "dual"
    if D.ap_mode >= 1 and fd_ok ~= false then
        local fp = U.clamp(D.fd_pitch, -15, 20)
        local fr = U.clamp(D.fd_roll, -30, 30)
        if dual then
            -- dual cue (figures 2-6, 3-7): magenta cross, horizontal bar = pitch
            -- command, vertical bar = roll command
            local mag = C.magenta
            local by = CY + U.clamp((fp - D.pitch) * k_px, -60, 60)
            local bx = CX + U.clamp((fr - roll) * 1.5, -60, 60)
            G.rect(CX - 52, by - 1.5, CX + 52, by + 1.5, mag)
            G.rect(bx - 1.5, CY - 52, bx + 1.5, CY + 52, mag)
        else
            -- single cue (FD_Aimer: FD only, AP_Aimer: AP engaged)
            G.push()
            G.rotate(CX, CY, roll)
            G.translate(0, (fp - D.pitch) * k_px)
            G.rotate(CX, CY, -fr)
            G.pic((D.ap_mode >= 2 and not P.fl.cut) and "AP_Aimer" or "FD_Aimer", 158.5, 108.5)
            G.pop()
        end
    end

    -- Roll scale (Pilot's Guide 2.1.2.1). OUT_Turn_Tri is the inverted zero
    -- mark, INN_Turn_Tri the roll pointer. Ground pointer (default): arc and
    -- zero mark turn with the horizon, the pointer stays at the top. Sky
    -- pointer: arc fixed, the pointer turns with the horizon. Roll_Indicator
    -- also holds the aircraft symbol, so only its symbol rows are drawn and
    -- the arc comes from Roll_Arc_Sheet (offline-generated art). With the
    -- elements at the top of the screen the arc is arc_k px smaller (see
    -- ARC_STEP) and the marks follow its top.
    if dual then
        dual_ylw = dual_ylw or G.hex("F0D000")
        local ylw, edge = dual_ylw, C.black
        for sgn = -1, 1, 2 do
            local x0, x1 = CX + sgn * 28, CX + sgn * 68
            G.rect(math.min(x0, x1) - 1, CY - 2, math.max(x0, x1) + 1, CY + 3, edge)
            G.rect(math.min(x0, x1), CY - 1, math.max(x0, x1), CY + 2, ylw)
            G.rect(x0 - 2, CY - 9, x0 + 2, CY + 3, edge)
            G.rect(x0 - 1, CY - 8, x0 + 1, CY + 2, ylw)
        end
        G.rect(CX - 3, CY - 2, CX + 3, CY + 4, edge)
        G.rect(CX - 2, CY - 1, CX + 2, CY + 3, ylw)
    end
    if not dual then
        clip(0, 0, 320, ROLL_ARC_BOTTOM)
        G.pic("Roll_Indicator", 159, 154)
        G.unclip()
    end
    if cfg.roll_pointer == "sky" then
        roll_arc()
        G.pic("OUT_Turn_Tri", 158.5, 210.5 - arc_k)
        std_turn_ref(D, 0)
        esp_marks(0)
        G.push()
        G.rotate(CX, CY, roll)
        G.pic("INN_Turn_Tri", 158.5, 200.5 - arc_k)
        G.pop()
    else
        G.push()
        G.rotate(CX, CY, roll)
        roll_arc()
        G.pic("OUT_Turn_Tri", 158.5, 210.5 - arc_k)
        G.pop()
        std_turn_ref(D, roll)
        esp_marks(roll)
        G.pic("INN_Turn_Tri", 158.5, 200.5 - arc_k)
    end
    -- tape shades over the roll arc (its ends run under the tapes on the real
    -- unit), then the aircraft symbol, whose right wing reaches the tape
    G.pic("Shades_Main", 160, 120)
    if not dual then G.pic("Aimer_1", 159, 111) end
    -- valid but not yet within the accuracy limits: attitude stays usable
    if st.att_state == "aligning" then aligning_label(173) end
end

-----------------------------------------------------------------------------
-- Vertical speed (VS_30config: +/-3000 fpm, VS_15config: +/-1500 fpm)
-----------------------------------------------------------------------------

-- Metric VSI (vs_unit = 1). The VS_*config scales have their fpm labels
-- baked in, so this scale is drawn in their style: grey ticks at the right
-- edge (labelled 7 x 2 px, the others 4 x 1 px every 1 m/s), labels in the
-- 6 px raster font left of them, nothing at zero. vsi_scale 15 -> +/-8 m/s
-- (labels 4 6 8, 1575 fpm), 30 -> +/-15 m/s (5 10 15, 2953 fpm). The tick at
-- +/-2 m/s stays but carries no label: it would sit half under the altitude
-- readout box (checked 2026-11-12; the 5 m/s labels of scale 30 are clear).
-- Our choice: no manual shows a metric VSI.
local VSI_METRIC = { [15] = { 8, 2 }, [30] = { 15, 5 } }
local FPM_PER_MPS = 1 / 0.00508
local vsi_tick_col
local VSI_LABEL_CLEAR = 30   -- px from the zero line: the altitude box (+-27) hides a label nearer than this
local function vsi_scale_metric(range_ms, step)
    vsi_tick_col = vsi_tick_col or G.hex("BFBFBF")
    local fs = G.rfont("bold", 6)
    for v = -range_ms, range_ms do
        local y = U.round(120.5 + v / range_ms * 107.5) + 0.5
        if v % step == 0 then
            G.rect(313.5, y - 1, 320, y + 1, vsi_tick_col)
            if v ~= 0 and math.abs(y - 120.5) >= VSI_LABEL_CLEAR then
                G.rstr(fs, tostring(math.abs(v)), 310.5, y - 3, vsi_tick_col, G.JR)
            end
        else
            G.rect(316.5, y - 0.5, 320, y + 0.5, vsi_tick_col)
        end
    end
end

local function vsi(D, st)
    -- only 15 / 30 have art and metric labels; anything else is 15
    local scale = (cfg.vsi_scale == 30) and 30 or 15
    local dir = (scale == 15) and "VS_15config/" or "VS_30config/"
    local range = scale * 100
    if cfg.vs_unit == 1 then
        local m = VSI_METRIC[scale]
        range = m[1] * FPM_PER_MPS
        vsi_scale_metric(m[1], m[2])
    else
        G.pic(dir .. "VS_Stripe_Full", 311, 121)
    end
    local k = 107 / range
    local vy = U.clamp(D.vs, -range, range) * k
    if math.abs(vy) > 0.5 then
        -- flush with the screen's right edge (x 320); at 319.5 a half column
        -- of sky showed beside it in the sim
        G.image(dir .. "VS_Stripe", 316, 121 + math.min(0, vy), 320, 121 + math.max(0, vy))
    end
    if D.alt_mode == 4 then
        G.pic("VS-Bug", 317.5, 120.5 + U.clamp(D.vs_bug, -range, range) * k)
    end
    -- VNAV required vertical speed (figure 2-27 only; the text never names
    -- it): a magenta ">" at the screen edge, under the VS pointer, while the
    -- VDI shows the VNAV chevron. The VS to fly the path at the current
    -- ground speed (inferred): -GS x 101.27 ft/min per kt x tan(path angle).
    if P.vnav(D, st) then
        local req = -D.gs * 101.27 * math.tan(math.rad(D.fms_vpa))
        local y = 120.5 + U.clamp(req, -range, range) * k
        G.poly(C.magenta, { 316, y, 319.5, y, 315.5, y + 8, 312, y + 8 })
        G.poly(C.magenta, { 316, y, 312, y - 8, 315.5, y - 8, 319.5, y })
    end
    G.pic(dir .. "VS_Arrow", 316, 120.5 + U.clamp(D.vs, -range, range) * 107.5 / range)
end

-----------------------------------------------------------------------------
-- Heading tape: ticks from HDG_Ticks (5 px per degree, KEY_FRAME 0 -> 898,
-- 360 -> -902), labels every 10 deg in the raster font where the old
-- HDG_Nums art had them: 7 px off-white, ink centre x 159 + 5 * (V - hdg),
-- baseline y 231
-----------------------------------------------------------------------------

local HDG_LABEL_PX, HDG_LABEL_BASE = 7, 231
local hdg_label_col

-- Heading source (g5_fail.lua): magnetic heading, or GPS ground track without
-- it (Pilot's Guide 1.4.1.2): "TRK" label, magenta value and track bug, and a
-- red-X "HDG" flag when an installed magnetometer has failed.
function P.dir_value(D, st)
    if st.valid.hdg_mode == "trk" then return D.track end
    return D.hdg
end

-- Heading tape failure banner (figure 1-9, AFMS 3-1) on a dark-red backing:
-- HEADING FAIL with a magnetometer installed, GPS FAIL on a track-only unit.
local banner_bg
local function heading_banner(magnetometer)
    banner_bg = banner_bg or G.hex("5A1010", 0.8)
    G.rect(65, 216, 234, 240, banner_bg)   -- the whole heading strip, flush
    if magnetometer then
        G.pic("Heading_Fail", 149.5, 227.5)
    else
        G.red_x(69, 218, 230, 237, 3)
        G.rstr_c(G.rfont("bold", 13), "GPS FAIL", 149.5, 221, C.yellow)
    end
end

-- small stacked unit glyphs ("kt", "°M"): `top` above `bottom`, ink centred on x
local function stacked(top, bottom, x, base, col, px)
    px = px or 4
    local fs = G.rfont("bold", px)
    G.rstr_c(fs, top, x, base + px + 1.5, col)
    if bottom ~= "" then G.rstr_c(fs, bottom, x, base, col) end
end
P.stacked = stacked

-- Altitude and vertical speed units (configuration mode Units page,
-- Installation Manual 6.3.6: alt_unit 0 feet / 1 meters, vs_unit 0 ft/min /
-- 1 m/s). The sim's values, the bugs and every threshold stay in feet and
-- ft/min (altitude alerting 1000 / 200 ft, Pilot's Guide 2.1.3.2, is the
-- same distance in meters); only what is shown is converted. No manual
-- shows a metric screen: tape, labels and steps in meters are our choice.
local M_PER_FT, MPS_PER_FPM = 0.3048, 0.00508
function P.alt_metric() return cfg.alt_unit == 1 end
function P.alt_value(ft) return (cfg.alt_unit == 1) and ft * M_PER_FT or ft end
function P.vs_metric() return cfg.vs_unit == 1 end
-- vertical speed reference: "+500" (ft/min, tens) or "+2.5" (m/s, tenths)
function P.vs_text(fpm)
    if cfg.vs_unit == 1 then
        local v = U.round(fpm * MPS_PER_FPM * 10) / 10
        if v == 0 then v = 0 end       -- no "-0.0"
        return string.format("%+.1f", v)
    end
    local v = U.round(fpm / 10) * 10
    return ((v < 0) and "-" or "+") .. tostring(math.abs(v))
end
-- altitude unit after a value, in the stacked style: "f" over "t", or a
-- lone "m" in the top slot, its top level with the "f" (like the original
-- Menu_Altitude_Units art, whose second cell is that "m"); base = the
-- bottom glyph's baseline
function P.alt_unit(x, base, col, px)
    px = px or 4
    if cfg.alt_unit == 1 then
        stacked("m", "", x, base + 1, col, px)
    else
        stacked("f", "t", x, base, col, px)
    end
end

local trk_label_col
local function heading_tape_body(D, st)
    local mode = st.valid.hdg_mode
    if mode == "fail" then
        heading_banner(cfg.magnetometer ~= 0)
        return
    end
    local trk = mode == "trk"
    local hdg = P.dir_value(D, st)
    G.pic("HDG_Shade", 149.5, 228.5)
    clip(65, 216, 234, 241)
    -- ticks sit on the strip's bottom edge (real unit): art rows 16..21 of 25
    G.pic("HDG_Ticks", 149.5 + 898 - hdg * 5, 225.5)
    hdg_label_col = hdg_label_col or G.hex("BFBFBF")
    local fs = G.rfont("bold", HDG_LABEL_PX)
    local v0 = math.floor((hdg - 20) / 10) * 10
    G.subpixel(true, false) -- labels slide with the ticks
    for v = v0, v0 + 40, 10 do
        G.rstr_c(fs, string.format("%03d", v % 360), 159 + 5 * (v - hdg), HDG_LABEL_BASE, hdg_label_col)
    end
    G.subpixel(false, false)
    -- bug: hollow while GPSS steers (figure 4-3); magenta selected track in
    -- track mode or with the GFC 500 in TRK (figure 2-13)
    -- on the tape's own scale (5 px / deg about x 159, like the labels and the
    -- course marker), parked half off at the tape's ends. Was 64.5 + r * 169
    -- with r over -18..+16 deg: about 1 deg low (user report).
    local bx = U.clamp(159 + 5 * U.angdiff(D.hdg_bug, hdg), 64.5, 233.5)
    local bug = P.bug_kind(D, st)
    G.pic(bug == "hollow" and "Bug_HDG_Hollow" or (bug == "trk" and "Bug_TRK" or "Bug_HDG"), bx, 220.5)
    -- selected course / DTK: small arrow in the source colour (figure 2-1)
    if D.hsi_show_h ~= 0 then
        local cx = 159 + 5 * U.angdiff(D.crs, hdg)
        if cx > 64 and cx < 235 then
            local col = nav_color(D)
            G.rect(cx - 1, 216, cx + 1, 220, col)
            G.poly(col, { cx - 3.5, 219.5, cx, 224.5, cx + 3.5, 219.5 })
        end
    end
    -- current ground track: magenta triangle on the tick line (Figure 2-12),
    -- shown while GPS ground speed makes the track meaningful
    if not trk and st.valid.gps and D.gs > 5 then
        local tx = 159 + 5 * U.angdiff(D.track, hdg)
        if tx > 62 and tx < 237 then
            G.poly(C.magenta, { tx - 4, 217, tx, 222, tx + 4, 217 })
        end
    end
    G.unclip()
    -- value box: "087°" (figure 2-1); in track mode one wider box holding
    -- grey "TRK", the magenta track, a stacked "°M" and the red-X "HDG"
    -- (figure 1-7). Digits: ~8 px advance, ~11 px glyphs (real unit).
    if trk then
        trk_label_col = trk_label_col or G.hex("B8B8B8")
        G.pic("TRK_Num_Box", 159, 231)
        G.rstr_c(G.rfont("bold", 8), "TRK", 121, 228, trk_label_col, -1)
        G.led("magenta", fmt_hdg(hdg), 149, 233, 0.45)
        stacked("°", "M", 168, 228, C.magenta, 5)
        if st.valid.hdg_flag then
            G.rstr_c(G.rfont("bold", 8), "HDG", 187, 228, C.yellow, -1)
            G.red_x(172, 226, 198, 237, 2)
        end
    else
        -- yellow digits and degree sign while the magnetic heading may be
        -- outside its accuracy limits (Pilot's Guide 1.4.1.2); box unchanged
        local deg = st.valid.hdg_degraded
        G.pic("HDG_Num_Box_W", 159, 231)
        G.led(deg and "yellow" or "white", fmt_hdg(hdg), 155.5, 233, 0.45)
        G.rstr(G.rfont("bold", 10), "°", 169.5, 228, deg and P.hdg_yellow() or C.white)
    end
end

-- the yellow of the degraded heading digits (LED font "yellow")
local hdg_ylw
function P.hdg_yellow()
    hdg_ylw = hdg_ylw or G.hex("E4E137")
    return hdg_ylw
end

-- Real unit power-up (photos): no heading tape at all while
-- ALIGNING; when it ends the tape slides down into place (HDG_IN_S, eased)
local HDG_IN_S = 0.3
local hdg_vis = 0

local function heading_tape(D, st)
    if hdg_vis <= 0 then return end
    if hdg_vis >= 1 then return heading_tape_body(D, st) end
    local e = 1 - (1 - hdg_vis) * (1 - hdg_vis)
    G.push()
    G.translate(0, (1 - e) * 26)
    heading_tape_body(D, st)
    G.pop()
end

-----------------------------------------------------------------------------
-- Battery status (Pilot's Guide 2.1.7, AFMS 3-4 / 4-2): top-left corner,
-- "99%" then the icon; H:MM once on battery for about a minute; lightning
-- bolt while charging, a hollow dashed bolt when it cannot charge; BATT
-- (battery fault) / NO BATT (not detected) flags. Shown always or only on
-- battery (show_battery); nothing when no battery is configured.
-----------------------------------------------------------------------------

-- By the percentage as displayed (whole number): 0..20 red, 21..40 amber, 41..100
-- green (Pilot's Guide 2.1.7 table; AFMS 4-2: the indicator changes from green
-- when the status has decreased below 41 %).
local function batt_frame(pct)
    return U.clamp(math.floor(U.round(pct) / 20.001), 0, 4)
end
P.batt_frame = batt_frame

function P.battery_shown(st)
    if st.mode < Sys.PFD then return false end
    if st.fail.no_batt or (st.fail.battery and st.batt_present) then return true end
    if not st.batt_present then return false end
    if cfg.show_battery == "always" then return true end
    return not st.ext_power or st.cannot_charge
end

local batt_flag_bg
function P.battery_box(st, y)
    if st.fail.no_batt or (st.fail.battery and st.batt_present) then
        batt_flag_bg = batt_flag_bg or G.hex("7A1010")
        G.fail_flag(st.fail.no_batt and "NO BATT" or "BATT", 1, y - 8.5, 64, y + 8.5, 8, batt_flag_bg)
        return
    end
    G.pic("BATT_PFD_Box", 32.5, y)
    local fs = G.rfont("bold", 9)
    local base = y - 4.5
    if not st.ext_power and st.on_batt_t >= 60 then
        -- remaining time; the box art carries the colon
        local m = math.max(0, math.floor(Sys.battery_minutes()))
        local h = math.min(9, math.floor(m / 60))
        G.rstr(fs, tostring(h), 9.5, base, C.white, G.JR)
        G.rstr(fs, string.format("%02d", math.min(59, m - h * 60)), 13.5, base, C.white)
    else
        G.rect(10, y - 4, 12, y + 2, C.black)
        G.rstr(fs, tostring(U.round(st.batt_pct)) .. "%", 3, base, C.white)
    end
    G.pic("BATT_Icon_25", 46, y, nil, batt_frame(st.batt_pct))
    if st.charging then
        G.pic("BATT_Charging_Icon", 45.5, y - 0.5)
    elseif st.cannot_charge then
        G.pic("BATT_NoCharge_Icon", 45.5, y - 0.5)
    end
end

-- GPSS selected (Pilot's Guide 4.1, figures 4-3 / 4-4, AFMS 4-3): a box
-- with a crossed-out heading bug and "GPSS"; "amber" when the GPSS data is
-- invalid (no GPS source, no GPS, no lateral guidance, the GAD 29 failed or
-- unpowered: PG 1.4.1.2, AFMS 3-3). The text calls it amber but figure 1-12
-- shows yellow, the colour the rest of the display uses for caution text
-- (VFR in figure 1-11, the heading digits): C.yellow. Only with an analog
-- autopilot interface (gpss_menu), not with a GFC 500.
function P.gpss_shown(D, gfc)
    return cfg.gpss_menu ~= 0 and not gfc and (D.hdg_is_gpss ~= 0 or D.gpss_status ~= 0)
end

function P.gpss_box(D, st, y)
    local gad29_lost = cfg.nav_interface == "arinc" and not st.valid.a429
    local ok = D.hsi_src == 2 and st.valid.gps and D.hsi_show_h ~= 0 and not gad29_lost
    local col = ok and C.white or C.yellow
    G.rect(0, y - 7, 56, y + 7, C.black)
    gpss_frame = gpss_frame or G.hex("808080")
    G.box(0.5, y - 6.5, 55.5, y + 6.5, gpss_frame, 1)
    G.pic("Bug_HDG", 12, y)
    G.line(4, y - 5, 20, y + 5, C.white, 1.5)
    G.line(4, y + 5, 20, y - 5, C.white, 1.5)
    G.rstr(G.rfont("bold", 8), "GPSS", 25, y - 4, col, nil, -1)  -- tight: the box is 55 px wide
end

-- which heading bug to draw: "hollow" (GPSS), "trk" (magenta selected
-- track) or "hdg"
function P.bug_kind(D, st)
    if D.hdg_is_gpss ~= 0 or D.gpss_status == 2 then return "hollow" end
    if st.valid.hdg_mode == "trk" or D.hdg_mode == 18 then return "trk" end
    return "hdg"
end

-----------------------------------------------------------------------------
-- Airspeed tape
-----------------------------------------------------------------------------

-- knots -> display unit (settings.ini: kt / mph / km/h). The whole airspeed
-- display (tape, limits, V-speeds, bug, readout, boxes) is in that unit, like
-- the real unit; speed_tape_min stays in display units.
local KT_TO = { [0] = 1, [1] = 1.15078, [2] = 1.852 }
local function speed_value(kt)
    return kt * (KT_TO[cfg.speed_unit] or 1)
end
P.speed_value = speed_value
local SPEED_LABEL = { [0] = "KT", [1] = "MPH", [2] = "KMH" }
function P.speed_label()
    return SPEED_LABEL[cfg.speed_unit] or "KT"
end

-- ground speed has its own unit (configuration mode Units page); -1 = the
-- airspeed unit
function P.gs_unit()
    local u = cfg.gs_unit or -1
    if u < 0 then return cfg.speed_unit end
    return u
end
function P.gs_value(kt)
    return kt * (KT_TO[P.gs_unit()] or 1)
end

-- band limits: configuration mode value (knots) or, at 0, the aircraft's
function P.vlimit(D, key)
    local v = cfg[key] or 0
    if v > 0 then return v end
    return D[key] or 0
end

local function strip(key, lo, hi, spd, x0, x1)
    if hi <= lo then return end
    local y0 = CY + 1 + (lo - spd) * PPK
    local y1 = CY + 1 + (hi - spd) * PPK
    if y1 < -2 or y0 > 242 then return end
    G.image(key, x0, math.max(y0, -2), x1, math.min(y1, 242))
end

-- { config key, marker art, letter drawn on the blank flag }
local VREFS = { { "vx", "vx_marker" }, { "vy", "vy_marker" }, { "va", "va_marker" }, { "vg", "vg_marker" },
    { "vr", "vflag_blank", "R" } }

-- A V-speed reference (configuration mode value, else the aircraft's) in
-- knots, or nil when there is none or it is implausible: missing / zero /
-- negative, below VSO or VREF_MIN, above VNE or VREF_MAX (Plane Maker
-- leaves unset limits at 999). Such a reference has no marker at all.
local VREF_MIN, VREF_MAX = 20, 990
function P.vref(D, key)
    local v = P.vlimit(D, key)
    local lo, hi = VREF_MIN, VREF_MAX
    local vso, vne = P.vlimit(D, "vso"), P.vlimit(D, "vne")
    if vso > lo and vso < hi then lo = vso end
    if vne > lo and vne < hi then hi = vne end
    if v < lo or v > hi then return nil end
    return v
end

local vyse_col, vletter_col
local function vline(D, key, col, spd)
    local kt = P.vref(D, key)
    if not kt then return end
    local v = speed_value(kt)
    vyse_col = vyse_col or G.hex("2F8CFF")
    local y = CY + 1 + (v - spd) * PPK
    G.rect(58, y - 1, 65, y + 1, col or vyse_col)
end

local function vmarker(ref, y)
    G.pic(ref[2], 71.5, y)
    -- letter cell of the art: x 6..12, rows 2..8 (baseline 4 px below the centre)
    if ref[3] then
        vletter_col = vletter_col or G.hex("80CBDC")
        G.glyph_c(G.rfont("bold", 9), ref[3], 73.5, y - 4, vletter_col)
    end
end

-- top edge of the GS / OAT boxes in the lower-left corner (screen y, not
-- displaced by the AP bar); see boxes_bottom
local function bottom_boxes_top()
    local top = 0
    if cfg.show_oat ~= 0 and oat_on then top = 13.5 end
    if cfg.show_gs ~= 0 and (cfg.gps_internal ~= 0 or cfg.gps_external ~= 0) then top = top + 19 end
    return top
end

-- 3-slot label field centre: slots are 11.6 px (20 x 0.58), so the boundary
-- between the last two slots is SPD_LABEL_CX + 5.8 = 39.5
local SPD_LABEL_CX = 33.7

-- airspeed unit stacked at the bottom-left of the tape, above the GS / OAT
-- boxes (real unit: "K" over "T")
local spd_unit_col
local function speed_unit_label()
    local s = P.speed_label()
    spd_unit_col = spd_unit_col or G.hex("BFBFBF")
    local fs = G.rfont("xbold", 7)
    local base = bottom_boxes_top() + 3 - yoff
    for i = #s, 1, -1 do
        G.rstr_c(fs, s:sub(i, i), 6, base + (#s - i) * 9, spd_unit_col)
    end
end

local vref_list = {}
local function vref_desc(a, b) return a[1] > b[1] end

-- Airspeed indication starts at speed_tape_min (Pilot's Guide 2.1.1: 30 kt).
-- Below it the readout shows dashes and the V-speeds are listed at the bottom
-- (2.1.1.1); all of them switch together, with speed_alive_hyst of hysteresis
-- so taxi-speed noise around the threshold does not make them flicker.
local function update_speed_alive(D)
    local ias = speed_value(D.ias)
    if spd_alive then
        if ias < cfg.speed_tape_min - cfg.speed_alive_hyst then spd_alive = false end
    elseif ias >= cfg.speed_tape_min then
        spd_alive = true
    end
end

local function speed_tape(D, st, gfc)
    -- the tape stops moving at speed_tape_floor (real unit: 20 kt, "30" just
    -- above the pointer); the readout comes alive at speed_tape_min (30 kt)
    local vmin = cfg.speed_tape_floor
    local ias = speed_value(D.ias)
    local vso, vs1, vno = speed_value(P.vlimit(D, "vso")), speed_value(P.vlimit(D, "vs1")), speed_value(P.vlimit(D, "vno"))
    local vne, vfe = speed_value(P.vlimit(D, "vne")), speed_value(P.vlimit(D, "vfe"))
    local spd = math.max(ias, vmin)
    -- the tape ends at its minimum speed: nothing is drawn below it (at low
    -- speed the red strip, ticks and labels stop at the pointer)
    local floor_y = math.max(0, CY + 1 + (vmin - spd) * PPK)

    -- colour strips (SPD_Strip_*, x 58..65; white line x 62..65)
    clip(58, floor_y, 65, 240)
    if vso > 0 then strip("SPD_Strip_Red", 0, vso, spd, 58, 65) end
    if vso > 0 and vs1 > vso then strip("SPD_Strip_White", vso, vs1, spd, 58, 65) end
    if vs1 > 0 and vno > vs1 then strip("SPD_Strip_Green", vs1, vno, spd, 58, 65) end
    if vno > 0 and vne > vno then strip("SPD_Strip_Yellow", vno, vne, spd, 58, 65) end
    if vso > 0 and vfe > vso then strip("SPD_Strip_White_Line", vso, vfe, spd, 62, 65) end
    if vne > 0 then
        local y = CY + 1 + (vne - spd) * PPK
        while y < 242 do
            G.image("SPD_Strip_Barber", 58, y, 65, y + 240)
            y = y + 240
        end
    end
    -- multi-engine: red line at VMC, blue line at VYSE (configuration mode)
    vline(D, "vmc", C.red, spd)
    vline(D, "vyse", vyse_col, spd)
    G.unclip()

    -- tick tape (30 kt cycle = 120 px; stops at the bottom below floor + 30).
    -- Ticks flush with the tape's right edge (x 65, Shades_Main), as on the
    -- real unit; minor ticks are right-aligned in the art
    local r
    if ias < vmin then r = -1
    elseif ias < vmin + 30 then r = -(1 - (ias - vmin) / 30)
    else r = (ias % 30) / 30 end
    local off = (r < 0) and (60.5 + (-r) * 120.5) or (60.5 - 120 * r)
    clip(0, floor_y, 65, 240)
    G.pic("SPD_Tape", 60, 120 + off)
    -- labels every 10 kt, right-aligned (real unit): the gap between the two
    -- digits of "30" on the left edge of the readout's drum window (x 39.5)
    local v = math.floor((spd - 40) / 10) * 10
    G.subpixel(false, true) -- labels slide with the ticks
    while v <= spd + 40 do
        if v >= vmin then
            G.led_field("offwhite", tostring(v), 3, SPD_LABEL_CX, CY + 1 + (v - spd) * PPK, 0.58)
        end
        v = v + 10
    end
    G.subpixel(false, false)
    G.unclip()

    -- trend vector (magenta, right of the strips)
    local trend = speed_value(D.ias_accel) * cfg.speed_trend_s * PPK
    if spd_alive and math.abs(trend) > 1 then
        local y = U.clamp(CY + 1 + trend, floor_y, 240)
        G.image("VS_15config/VS_Stripe", 65.5, math.min(CY + 1, y), 69.5, math.max(CY + 1, y))
    end

    -- V-speed references. Below the tape minimum they are listed in speed
    -- order (highest on top) like the real unit, stacked on top of the GS /
    -- OAT boxes: the boxes keep their place, the list moves up.
    local n = 0
    for _, ref in ipairs(VREFS) do
        local val = P.vref(D, ref[1])
        if val then
            val = speed_value(val)
            if not spd_alive then
                n = n + 1
                local e = vref_list[n] or {}
                e[1], e[2] = val, ref
                vref_list[n] = e
            else
                local y = CY + 1 + (val - spd) * PPK
                if y > 4 and y < 236 then vmarker(ref, y) end
            end
        end
    end
    for i = #vref_list, n + 1, -1 do vref_list[i] = nil end
    if n > 0 then
        table.sort(vref_list, vref_desc)
        -- real unit: 15 px pitch, first entry ~8.5 px above the box edge
        local base = bottom_boxes_top() + 8.5 - yoff
        for i = 1, n do
            local y = base + (n - i) * 15
            vmarker(vref_list[i][2], y)
            G.led_field("cyan_lr", tostring(U.round(vref_list[i][1])), 3, 48, y + 1, 0.9)
        end
    end

    speed_unit_label()

    -- airspeed reference bug: an autopilot with an IAS mode, while in it
    -- (Pilot's Guide 3.3.4.5)
    if P.ias_mode() and D.alt_mode == 5 then
        local rb = U.clamp((speed_value(D.spd_bug) - (spd - 30)) / 60, 0, 1)
        G.pic("Bug_SPD", 59.5, 0.5 + rb * 240)
    end
end

-----------------------------------------------------------------------------
-- Altimeter tape
-----------------------------------------------------------------------------

-- old gen_LEDs (x = POS - 7): "Large xx000" SIZE 0.6 at 250 (+dt), below
-- 10000 ft "Small 00xxx" 0.49 at 262 (+ind +dt); above, "Single Digit" 0.49
-- at 257 and "Smaller 000xx" 0.36 at 268 (+ind +dt)
-- The old panel positions sat ~8 px left of the real unit's labels and ran
-- into the major ticks (Pilot's Guide figure 2-9: "2700" spans x 251..288);
-- five-digit labels move only 4 px so they stay clear of the VSI scale.
local function alt_label(a, y, font)
    local aa = math.abs(a)
    local large = math.floor(aa / 1000)
    local small = aa % 1000
    local dt = ((large >= 10) and 12 or 0) + ((aa >= 10000) and 4 or 8)
    local ind = (large > 0) and 12 or 0
    local sign = (a < 0) and "-" or ""
    if large > 0 then
        G.led_field(font, sign .. tostring(large), 2, 243 + dt, y, 0.6)
        if aa >= 10000 then
            G.led_field(font, tostring(math.floor(small / 100)), 1, 250 + ind + dt, y, 0.49)
            G.led_field(font, string.format("%02d", small % 100), 2, 261 + ind + dt, y, 0.36)
        else
            G.led_field(font, string.format("%03d", small), 3, 255 + ind + dt, y, 0.49)
        end
    else
        G.led_field(font, sign .. tostring(small), 3, 255 + dt, y, 0.49)
    end
end

-- in the display unit (P.alt_value): in meters the tape keeps its geometry,
-- so it spans 400 m with labels every 100 m and ticks every 20 m
local function altitude_tape(D, st)
    local alt = P.alt_value(D.alt)
    local bug = P.alt_value(D.alt_bug)
    clip(234, 0, 296, 240)
    local r = (alt % 400) / 400
    -- ticks flush with the tape's left edge (x 234, Shades_Main), real unit
    G.pic("ALT_Tape", 239, 120 + 121 - 240 * r)
    -- the selected altitude's label is cyan whenever it is on the tape
    -- (figures 2-9, 2-14), autopilot or not
    local hl = true
    local hl_val = U.round(bug / 100) * 100
    local a = math.floor((alt - 260) / 100) * 100
    G.subpixel(false, true) -- labels slide with the ticks
    while a <= alt + 260 do
        local font = (hl and a == hl_val) and "cyan" or "offwhite"
        alt_label(a, CY + 1 + (a - alt) * PPF, font)
        a = a + 100
    end
    G.subpixel(false, false)
    local rb = U.clamp((bug - (alt - 200)) / 400, 0, 1)
    G.pic("Bug_ALT", 239.5, 0.5 + rb * 240)
    G.unclip()
end

-----------------------------------------------------------------------------
-- Rolling readouts (SPD_ALT_Box + digit strips + SPD_ALT_Shade)
-----------------------------------------------------------------------------

-- Digit drums in raster fonts (G.roll), placed like the old 0..9 strip images:
-- large digits are 16 px with a 25 px pitch, the altitude tens 12 px labels
-- every 20 ft at 19.75 px. base = baseline of digit 0 at value 0. Large
-- altitude digits start at the thousands (real-unit photo:
-- "5" large, "0" + drum "00" small); the hundreds digit is the drum's size,
-- on the drum's baseline.
-- The drums roll with sub-pixel motion (G.subpixel); the rest baselines are
-- whole pixels so a still digit stays crisp.
local BIG, SMALL = 16, 12
local P_BIG = 25
local SPD_BASE, ALT_BASE = 113, 114
local ALT10_BASE, ALT10_PITCH = 115, 9.875 -- per 10 ft

-- Airspeed pointer colours (Pilot's Guide 2.1.1): the pointer turns red at
-- VNE; the digits turn yellow while the 6 s trend vector crosses VNE.
-- Interior of the speed pointer in SPD_ALT_Box (drawn at 159, 121): body
-- x 6..54 y 109..133, drum window x 40..55 y 94..148, arrow tip at x 58.
local spd_red_col
local function speed_pointer_fill(col)
    G.rect(6, 109, 54, 133, col)
    G.rect(40, 94, 55, 148, col)
    G.poly(col, { 54, 127, 58, 121, 54, 115 })
end

local function speed_alert(D)
    local vne = P.vlimit(D, "vne")
    if vne <= 0 then return nil end
    if D.ias >= vne then return "red" end
    if D.ias + D.ias_accel * cfg.speed_trend_s >= vne then return "yellow" end
    return nil
end

local function readouts(D, st)
    G.pic("SPD_ALT_Box", 159, 121)
    G.subpixel(false, true) -- the drums roll smoothly
    do
        -- airspeed
        local spd = speed_value(D.ias)
        local alert = speed_alert(D)
        if alert == "red" then
            spd_red_col = spd_red_col or G.hex("E02010")
            speed_pointer_fill(spd_red_col)
        end
        local dcol = (alert == "yellow") and C.yellow or C.white
        if not spd_alive then
            -- one dash under each digit lane: tens lane centre x 30.5, ones
            -- window x 39..54 (centre 46.5). No_SPD holds both dashes
            -- (columns 0..6, centre 3.5, and 16..23, ink centre 20).
            clip(6, 110, 38, 133)
            G.pic("No_SPD", 30.5 - 3.5 + 12, 121)
            G.unclip()
            clip(38, 95, 54, 148)
            G.pic("No_SPD", 46.5 - 20 + 12, 121)
            G.unclip()
        else
            local fs = G.rfont("bold", BIG)
            local ones = spd % 10
            local f10 = (ones > 9) and (ones - 9) or 0
            local f100 = (spd % 100 > 99) and (spd % 100 - 99) or 0
            clip(6, 110, 38, 133)
            G.roll(fs, 14.5, SPD_BASE, math.floor(spd / 100) % 10 + f100, P_BIG, dcol, true)
            G.roll(fs, 30.5, SPD_BASE, math.floor(spd / 10) % 10 + f10, P_BIG, dcol)
            G.unclip()
            clip(38, 95, 53, 148)
            G.roll(fs, 46.5, SPD_BASE, ones, P_BIG, dcol)
            G.unclip()
        end

        -- altitude
        local a = math.max(P.alt_value(D.alt), 0)
        local last2 = a % 100
        local h = math.floor(a / 100) % 10
        local th = math.floor(a / 1000) % 10
        local tth = math.floor(a / 10000) % 10
        local fh = (last2 > 80) and (last2 - 80) / 20 or 0
        local fth = (h == 9) and fh or 0
        local ftth = (th == 9) and fth or 0
        -- tens: "00".."80" labels, higher values above
        clip(286, 97, 311, 146)
        local fs = G.rfont("bold", SMALL)
        local t10 = math.floor(a / 10) % 10 + (a % 10) / 10
        local k0 = math.floor(t10 / 2) * 2
        for k = k0 - 4, k0 + 6, 2 do
            G.rstr(fs, string.format("%02d", (k * 10) % 100), 299.5, ALT10_BASE + (k - t10) * ALT10_PITCH, C.white, G.JC)
        end
        G.unclip()
        -- body interior x 247..286 (column 286 is the box edge)
        clip(247, 108, 286, 135)
        fs = G.rfont("bold", BIG)
        if a > 80 then
            G.roll(G.rfont("bold", SMALL), 280.5, ALT10_BASE, h + fh, 2 * ALT10_PITCH, C.white)
        end
        G.roll(fs, 268, ALT_BASE, th + fth, P_BIG, C.white, a < 9980)
        if a > 9980 then G.roll(fs, 255, ALT_BASE, tth + ftth, P_BIG, C.white, true) end
        G.unclip()
    end
    G.subpixel(false, false)
    G.pic("SPD_ALT_Shade", 166 - 7, 121)
end

-----------------------------------------------------------------------------
-- Slip / turn rate / CDI / VDI / message icon (not displaced by the AP bar)
-----------------------------------------------------------------------------

local turn_rate = 0
local last_hdg = nil

-- Roll scale levels (from real-unit photos). The elements
-- stacked at the top of the screen, the AFCS bar (BAR_H) and below it the
-- heading tape (HDG_H, hidden while ALIGNING), each take ARC_STEP px off the
-- arc radius; the zero mark always sits against the lowest one, and the
-- attitude centre (with the tapes and readouts) takes up the rest of its
-- height. Pilot's Guide screenshots, bar on / off with the heading tape: R
-- 84.9 -> 78.2, attitude 7 px down, heading tape 14 px down. The artwork is
-- the one-element layout (heading tape, no bar). Animated in whole pixels
-- (one arc cell per pixel): the bar slides in from above with the top row,
-- eased over BAR_S, the heading tape as heading_tape slides it in; at once
-- when the PFD comes up or the sim is paused.
local ARC_STEP, BAR_H, HDG_H, HDG_SLIDE = 7, 14, 24, 26
local BAR_S = 0.25
local bar_v, bar_target, bar_snap, bar_gfc = 0, 0, true, false

function P.speed_alive() return spd_alive end

-- The unit's view of the navigation data (G5.lua draw_screen): no CDI / VDI
-- (and so no NO GP, g5_sim Sim.update_no_gp) with Navigation Data disabled,
-- nor with a GPS source while GPS navigation is lost. One rule for the draw
-- (G5.lua) and the mode flashes (P.update), so the two cannot drift apart.
-- P.mask_nav returns what P.unmask_nav puts back (no table: called every
-- frame).
function P.nav_masked(D, st)
    return cfg.nav_data == 0 or (D.hsi_src == 2 and st.gps_nav_lost)
end

function P.mask_nav(D, st)
    local sh, sv, ng = D.hsi_show_h, D.hsi_show_v, D.no_gp
    if P.nav_masked(D, st) then
        D.hsi_show_h, D.hsi_show_v, D.no_gp = 0, 0, false
    end
    return sh, sv, ng
end

function P.unmask_nav(D, sh, sv, ng)
    D.hsi_show_h, D.hsi_show_v, D.no_gp = sh, sv, ng
end

function P.update(dt, D)
    update_speed_alive(D)
    local st = Sys.st
    esp_anim(dt, D, st)
    P.trim_update(D, st, dt)
    -- every frame on any page: a capture that starts on the HSI page shows
    -- on the PFD page too
    P.cap_update(D, st)
    if st.aligning or st.mode < Sys.PFD then
        hdg_vis = 0
    else
        hdg_vis = U.approach(hdg_vis, 1, 1 / HDG_IN_S, dt)
    end
    if st.mode == Sys.PFD then
        -- the draw sees the nav data masked (P.mask_nav, G5.lua); track the
        -- mode flashes on that same view
        local sh, sv, ng = P.mask_nav(D, st)
        local ok, err = pcall(P.track_afcs, D, st)
        P.unmask_nav(D, sh, sv, ng)
        if not ok then error(err, 0) end
        bar_target = P.bar_wanted(D, st, bar_gfc) and 1 or 0
        if dt > 0 then
            bar_v = U.approach(bar_v, bar_target, 1 / BAR_S, dt)
        else
            bar_snap = true
        end
    else
        P.fl.reseed = true
        bar_snap = true
    end
    -- turn rate from the AHRS heading (deg/s), lightly smoothed
    if last_hdg ~= nil and dt > 0 then
        local r = U.angdiff(D.hdg, last_hdg) / dt
        -- a new flight / position jump is not a turn
        if math.abs(r) > 100 then r = 0 end
        turn_rate = turn_rate + (r - turn_rate) * math.min(1, dt * 4)
    end
    last_hdg = D.hdg
end

local function slip_turn(D)
    G.pic("Turn_Rate_Indicator", 159, 5)
    -- trend vector: the 8 px wide Turn_Rate_Tape (tip at its top) laid on
    -- its side along the bottom edge, stretched to the rate (figure 2-11)
    local px = U.clamp(turn_rate / 3 * 41.5, -62, 62)
    if math.abs(px) > 0.5 then
        G.push()
        G.rotate(159, 4.5, px > 0 and -90 or 90)
        G.image("Turn_Rate_Tape", 155, 4.5, 163, 4.5 + math.abs(px))
        G.pop()
    end
    G.pic("Slip_Indicator_Box", 159, 24)
    G.pic("Slip_Ball", 159 - U.clamp(D.slip, -7, 7) * 27 / 7, 23)
end


-- Lateral deviation (Horizontal_GS: 112 x 15 box at the old dev-mode POS,
-- centre line on the aircraft symbol x 159, dots every 21.5 px). NAV source
-- with a localizer tuned but no signal: "NO LOC" in place of the inner dots
-- and centre line, as on the real unit. Half-pixel y keeps the edges on pixels.
local CDI_X, CDI_Y, CDI_DOT = 159, 45.5, 21.5

local function cdi_pfd(D)
    local nav = D.hsi_src ~= 2
    if D.hsi_show_h ~= 0 then
        local col = nav_color(D)
        G.pic("Horizontal_GS", CDI_X, CDI_Y)
        -- pointer: magenta triangle for GPS, green diamond for VOR / LOC
        -- (figures 2-1, 2-21); no source label on the PFD
        local x = CDI_X + U.clamp(D.hsi_hdef, -2.3, 2.3) * CDI_DOT
        -- antialiased sprites (offline-generated), tinted
        if D.hsi_src == 2 then
            G.pic("Nav_Triangle", x, CDI_Y + 0.5, col)
        else
            G.pic("Nav_Diamond", x, CDI_Y, col)
        end
    elseif nav and loc_tuned(D) then
        local x0, x1, y0, y1 = CDI_X - 56, CDI_X + 56, CDI_Y - 7.5, CDI_Y + 7.5
        local m = 33   -- between the outer (+-43) and inner (+-22) dots
        clip(x0, y0, CDI_X - m, y1) G.pic("Horizontal_GS", CDI_X, CDI_Y) G.unclip()
        clip(CDI_X + m, y0, x1, y1) G.pic("Horizontal_GS", CDI_X, CDI_Y) G.unclip()
        clip(CDI_X - m, y0, CDI_X + m, y0 + 1) G.pic("Horizontal_GS", CDI_X, CDI_Y) G.unclip()
        clip(CDI_X - m, y1 - 1, CDI_X + m, y1) G.pic("Horizontal_GS", CDI_X, CDI_Y) G.unclip()
        G.rect(CDI_X - m, y0 + 1, CDI_X + m, y1 - 1, G.black_alpha(0.65))
        G.textc("NO LOC", CDI_X, CDI_Y, 9, C.white, G.JC, G.font)
    end
end

-- Vertical deviation (Vert_GS_Box 13 x 113 at the old POS: a label cell on
-- top, centre line on the altitude pointer y 121.5, dots every ~18.75 px).
-- Localizer tuned without a glideslope: "NO GS" between the outer dots.
local VDI_X, VDI_Y, VDI_DOT = 226.5, 128, 18.75
local VDI_C = VDI_Y - 6.5

-- VNAV (Pilot's Guide 2.3.4, figures 2-27 / 2-28; p.26 / p.78 HSI figures):
-- the VNAV path on the VDI as a magenta "<" under a magenta "V" (the VNAV
-- source label), the PFD's VSI also gets the path's vertical speed (vsi).
-- Sign of X-Plane's fms_vtk_pilot: +1 takes a positive value as the
-- aircraft above the path (the chevron goes below the centre).
-- Assumed, not verified in the sim: if the chevron goes up above a VNAV
-- descent path, flip it to -1.
local VNAV_SIGN = 1

-- VNAV deviation in dots (+ = path above the aircraft, chevron up: the
-- opposite sign of hsi_vdef, whose + is the aircraft above the path, diamond
-- below centre), or nil when the data mean nothing. Our condition (the sim has
-- no "VNAV deviation valid"; Pilot's Guide 3.3.4.6: shown while VNAV data
-- come in, a descent leg captured):
--   * Navigation Data enabled, GPS source, GPS course data (not lost with
--     the GAD 29), and no glideslope / glidepath on the VDI (GS / GP use the
--     same box and have priority);
--   * a descent path: fms_vpa_pilot > 0;
--   * the autopilot's VNAV armed / active (vnav_status), or the top of
--     descent less than a minute ahead (0 < fms_distance_to_tod_pilot <=
--     GS / 60 nm). 0 is also what the sim reads with no TOD computed (seen
--     2026-10-29: tod 0, vpa 0, fpta -1000 for a plan with altitudes), so 0
--     alone never counts as "near" (review 2026-10-29);
--   * above the path's target altitude (fms_fpta_pilot, when given).
-- Full scale (the outer, 2nd dot) = the VNAV Deviation Scale (vnav_dev_scale,
-- Installation Manual 5.3.1 note 5): dots = 2 x deviation / scale.
-- NO GP (D.no_gp, g5_sim Sim.update_no_gp) has the VDI before VNAV (our rule).
function P.vnav(D, st)
    if cfg.nav_data == 0 or D.hsi_src ~= 2 or D.hsi_show_v ~= 0 or st.gps_nav_lost or D.no_gp then return nil end
    if (D.fms_vpa or 0) <= 0 then return nil end
    local tod = D.fms_tod or 0
    local near_tod = tod > 0 and tod <= math.max(0, D.gs) / 60
    if D.vnav_status == 0 and not near_tod then return nil end
    if (D.fms_fpta or 0) > 0 and D.alt <= D.fms_fpta then return nil end
    return -VNAV_SIGN * 2 * (D.fms_vtk or 0) / (cfg.vnav_dev_scale or 500)
end

-- the chevron: apex at x0 (the box's left inner edge), 10 x 20 px, 4 px
-- across each arm; pegged at 2.4 dots like the diamond and clipped by the
-- box interior y_lo..y_hi (PG p.26: only the upper arm left at the end)
function P.vnav_chevron(x0, cy, dot, dots, y_lo, y_hi)
    local y = cy + U.clamp(dots, -2.4, 2.4) * dot
    clip(x0, y_lo, x0 + 10, y_hi)
    G.poly(C.magenta, { x0, y, x0 + 4, y, x0 + 10, y + 10, x0 + 6, y + 10 })
    G.poly(C.magenta, { x0, y, x0 + 6, y - 10, x0 + 10, y - 10, x0 + 4, y })
    G.unclip()
end

local function vdi(D, st)
    local x = VDI_X
    local vn = P.vnav(D, st)
    -- a localizer source without a usable glideslope: NO GS, no diamond (issue #5)
    local loc, gs_ok = P.nav_gs_ok(D)
    local nogs = D.hsi_src ~= 2 and loc and not gs_ok
    if vn then
        G.pic("Vert_GS_Box", x, VDI_Y)
        G.rstr_c(G.rfont("bold", 8), "V", x, VDI_Y + 45, C.magenta)
        -- interior: x 221..232, below the label cell (y 72.5 .. 169.5)
        P.vnav_chevron(x - 5.5, VDI_C, VDI_DOT, vn, VDI_Y - 55.5, VDI_Y + 41.5)
    elseif D.hsi_show_v ~= 0 and not nogs then
        local col = nav_color(D)
        G.pic("Vert_GS_Box", x, VDI_Y)
        -- hsi_vdef > 0 = aircraft above the path (X-Plane, KLAF ILS 10, 2026-10-29:
        -- +1.80 at 325 ft above, -0.86 at 152 ft below): diamond below centre
        local y = VDI_C - U.clamp(D.hsi_vdef, -2.4, 2.4) * VDI_DOT
        G.pic("Nav_Diamond", x, y, col)
        -- label cell: magenta "G" for a GPS glidepath, empty for an ILS
        -- glideslope (figures 2-23, 2-25)
        if D.hsi_src == 2 then G.rstr_c(G.rfont("bold", 8), "G", x, VDI_Y + 45, C.magenta) end
    elseif (D.hsi_src == 2 and D.no_gp) or nogs then
        -- NO GS (a localizer without a glideslope) and NO GP (the GPS approach
        -- lost its glidepath, D.no_gp): the manual has no NO GP figure, so it
        -- looks like NO GS (our rule)
        local x0, x1, y0, y1 = x - 6.5, x + 6.5, VDI_C - 28, VDI_C + 28
        clip(x0, VDI_Y - 56.5, x1, y0) G.pic("Vert_GS_Box", x, VDI_Y) G.unclip()
        clip(x0, y1, x1, VDI_Y + 56.5) G.pic("Vert_GS_Box", x, VDI_Y) G.unclip()
        clip(x0, y0, x0 + 1, y1) G.pic("Vert_GS_Box", x, VDI_Y) G.unclip()
        clip(x1 - 1, y0, x1, y1) G.pic("Vert_GS_Box", x, VDI_Y) G.unclip()
        G.rect(x0 + 1, y0, x1 - 1, y1, G.black_alpha(0.65))
        G.textc("N", x, VDI_C + 15, 9, C.white, G.JC, G.font)
        G.textc("O", x, VDI_C + 4, 9, C.white, G.JC, G.font)
        G.textc("G", x, VDI_C - 11, 9, C.white, G.JC, G.font)
        G.textc(D.hsi_src == 2 and "P" or "S", x, VDI_C - 22, 9, C.white, G.JC, G.font)
    end
end

-----------------------------------------------------------------------------
-- Air data failure (Pilot's Guide figure 1-2): both tapes, the readouts, the
-- VSI and the selected altitude give way to dark panels with a red X and
-- "AIRSPEED FAIL" / "ALTITUDE FAIL" in stacked yellow letters. Drawn in the
-- displaced (AP bar) frame; the bottom boxes are not displaced.
-----------------------------------------------------------------------------

local air_fail_bg
local function air_fail()
    air_fail_bg = air_fail_bg or G.hex("3C1410")
    local fs = G.rfont("bold", 12)
    -- flush: screen edge, tape edge (x 65), top, and the GS / OAT boxes below
    local x0, y0, x1, y1 = 0, bottom_boxes_top() - yoff, 65, 240
    -- both red X's end on one row at the bottom (user report 2026-11-24): 2 px
    -- above the higher of the two panel bottoms (the altitude panel's is y 19),
    -- cut flat there (the butt ends of the two differently slanted X's would
    -- reach down by different fractions of a pixel); the tops stay 2 px below
    -- the screen top
    local xb = math.max(y0, 19 - yoff) + 2
    G.rect(x0, y0, x1, y1, air_fail_bg)
    G.clip(x0, xb, x1, y1)
    G.red_x(x0 + 2, xb, x1 - 2, y1 - 2, 5)
    G.unclip()
    local cy = (y0 + y1) / 2
    G.vtext(fs, "AIRSPEED", 19, cy, 18, C.yellow)
    G.vtext(fs, "FAIL", 46, cy, 18, C.yellow)
    -- flush with the tape edge (x 234), the screen edge and the baro box (top y 19)
    x0, y0, x1, y1 = 234, 19 - yoff, 320, 240
    G.rect(x0, y0, x1, y1, air_fail_bg)
    G.clip(x0, xb, x1, y1)
    G.red_x(x0 + 2, xb, x1 - 2, y1 - 2, 5)
    G.unclip()
    cy = (y0 + y1) / 2
    G.vtext(fs, "ALTITUDE", 262, cy, 18, C.yellow)
    G.vtext(fs, "FAIL", 292, cy, 18, C.yellow)
end

-----------------------------------------------------------------------------
-- Data boxes
-----------------------------------------------------------------------------


-- OAT box in the lower-left corner, 13 px tall (also the HSI's on an
-- HSI-only installation, g5_hsi.lua); red-X flag without OAT (AFMS 3-3)
function P.oat_box(D, st)
    local t = (cfg.temp_unit == 1) and D.oat_c or (D.oat_c * 9 / 5 + 32)
    if st.valid.oat then
        G.pic("OAT_Box", 32.5, 6.5)
        G.led_field("white_lr", tostring(U.round(t)), 3, 42.5, 7, 0.63)
        G.pic(cfg.temp_unit == 1 and "OAT_C" or "OAT_F", 57.5, 6.5)
    else
        G.fail_flag("OAT", 1, 0, 64, 13, 7)
    end
end

local baro_unit_col
local function boxes_bottom(D, st)
    -- baro (Baro_Box, inHg 2 decimals, or hPa / mb as the integer; Pilot's
    -- Guide 2.1.3.1, Units page "Pressure")
    -- inHg as on the real unit: "29.92" then a stacked "in" (Baro_Unit_in,
    -- offline-generated art); the period takes a 5 px gap. No manual
    -- shows hPa or mb; our look (unverified): mb = "1013" with a stacked
    -- "m" over "b" where the "in" is, hPa = the digits moved left and a
    -- small "hPa" after them, inside the box
    G.pic("Baro_Box", 277, 9.5)       -- x 234..320 (was half a px short at the edge)
    baro_unit_col = baro_unit_col or G.hex("95CFDC")   -- the digits' / Baro_Unit_in cyan
    if cfg.baro_unit == 1 then
        G.led_field("cyan_lr", tostring(U.round(D.baro * 33.8639)), 4, 266, 9, 0.95)
        G.rstr(G.rfont("bold", 6), "hPa", 289, 4, baro_unit_col)
    elseif cfg.baro_unit == 2 then
        G.led_field("cyan_lr", tostring(U.round(D.baro * 33.8639)), 4, 275, 9, 0.95)
        stacked("m", "b", 303.5, 3, baro_unit_col, 4)
    else
        G.led("cyan_lr", string.format("%.2f", D.baro), 275, 9, 0.95, 5)
        G.pic("Baro_Unit_in", 303.5, 9.5)
    end
    -- VS target (VS mode)
    local da_y0 = 19
    if D.alt_mode == 4 and st.valid.air then
        -- "+500" / "-500" (figure 3-11)
        G.pic("VS_Box", 277, 26.5)
        G.led_field("cyan_lr", P.vs_text(D.vs_bug), 5, 271, 27, 0.93)
        da_y0 = 36
    end
    -- density altitude above the baro box, with an OAT probe, while there is
    -- no airspeed (on the ground: Installation Manual figure 6-4; the in-flight
    -- figures with a GAD 13 have none)
    -- Also while ALIGNING (real-unit video; changed from the earlier
    -- "appears with the heading").
    if cfg.show_density_alt ~= 0 and cfg.show_oat ~= 0 and st.valid.oat and st.valid.air
        and not spd_alive then
        local pa = D.alt + (29.92 - D.baro) * 1000
        local da = pa + 118.8 * (D.oat_c - (15 - 1.98 * pa / 1000))
        G.rect(234, da_y0, 319, da_y0 + 24, C.black)
        G.box(234.5, da_y0 + 0.5, 318.5, da_y0 + 23.5, C.white, 1)
        G.rstr_c(G.rfont("bold", 6), "DENSITY ALT", 276.5, da_y0 + 15, C.white)
        -- feet to the 100, meters to the 10
        local dv = P.alt_metric() and U.round(P.alt_value(da) / 10) * 10 or U.round(da / 100) * 100
        G.rstr_c(G.rfont("bold", 9), tostring(dv), 276.5, da_y0 + 3, C.white)
    end
    -- OAT and GS (GS moves up 13 px when OAT is shown). Digit sizes are the
    -- old gen_LED SIZEs: OAT digits match the small "F" (real unit).
    local up = 0
    if cfg.show_oat ~= 0 and oat_on then
        P.oat_box(D, st)
        up = 13
    end
    -- no GPS configured at all: no ground speed (Maintenance Manual 8);
    -- configured but lost: red X
    if cfg.show_gs ~= 0 and (cfg.gps_internal ~= 0 or cfg.gps_external ~= 0) then
        if st.valid.gps then
            G.pic("GS_Box", 32.5, 9.5 + up)
            G.led_field("magenta_lr", tostring(U.round(P.gs_value(D.gs))), 3, 39, 10 + up, 0.99)
            if P.gs_unit() == 0 then stacked("k", "t", 58.5, 5 + up, C.magenta) end
        else
            G.fail_flag("GS", 1, up + 1, 64, up + 18, 8)
        end
    end
    -- [!]: flashes until the message list has been viewed (Pilot's Guide 1.6)
    if st.has_msg and (not st.msg_unseen or U.blink(st.clock)) then
        G.pic("Has_message_Icon", 96.5, 21.5)
    end
end

-- Drop shadow behind a framed box (real-unit photo: a ~2 px dark
-- band outside the white frame of the TAS and selected-altitude boxes, seen
-- against the sky). Two stacked translucent rings, darkest next to the frame;
-- the opaque box covers the middle. cx, cy, w, h = the box image.
local function box_shadow(cx, cy, w, h)
    local x0, y0, x1, y1 = cx - w / 2, cy - h / 2, cx + w / 2, cy + h / 2
    G.rect(x0 - 2, y0 - 2, x1 + 2, y1 + 2, G.black_alpha(0.35))
    G.rect(x0 - 1, y0 - 1, x1 + 1, y1 + 1, G.black_alpha(0.45))
end

-- The autopilot has an IAS mode (the port's cap_ias_mode, else the installer's
-- gfc500 setting / laminar/gfc500/installed): the airspeed reference bug and
-- box while X-Plane is in that mode
function P.ias_mode()
    local E = P.Esp
    return E ~= nil and E.pic.ias_mode
end

-- MAXSPD / MINSPD (Pilot's Guide 3.4.2, figures 3-23 / 3-24, table 3-11):
-- the autopilot unit is holding the speed off a configured limit. From the
-- port's speed_protect field (autopilot on or off) when the provider has it,
-- else only the ESP half (g5_esp: esp_engaged bits 4 / 8). Both set: MAXSPD.
-- Needs valid air data (the tag sits on the speed tape's top).
function P.spd_protect(D, st)
    local E = P.Esp
    if E == nil or not E.speed_tag_ok() or not st.valid.air or not P.esp_att_ok(st) then return nil end
    if E.overspeed then return "MAXSPD" end
    if E.underspeed then return "MINSPD" end
    return nil
end

-- black on a filled yellow box, no frame, 66 x 18 at the top of the stack
-- (the TAS box's slot, which it replaces); bold 10 like the AP bar words
local function spd_protect_tag(word, top)
    G.rect(0, top - 9.5, 66, top + 8.5, C.yellow)
    G.rstr_c(G.rfont("bold", 10), word, 32.5, top - 5.5, C.black)
end

local alt_unit_cols   -- the art's "ft" colours: cyan, alert yellow
local function boxes_top(D, st, gfc)
    local air = st.valid.air
    -- with failed air data the AIRSPEED / ALTITUDE FAIL panels take the corners
    -- (the selected-altitude box goes; the selected-heading box stays)
    local tas_shown = cfg.show_tas ~= 0 and air
    local tag = P.spd_protect(D, st)
    -- top-left stack (figure 2-1): battery status, TAS (or MAXSPD / MINSPD),
    -- IAS reference
    local top = 231.5
    if P.battery_shown(st) then
        P.battery_box(st, top)
        top = top - 18
    end
    if P.gpss_shown(D, gfc) then
        P.gpss_box(D, st, top + 1.5)
        top = top - 15
    end
    if P.ias_mode() and D.alt_mode == 5 and air then
        local dn = (tas_shown or tag) and -17 or 0
        G.pic("SPD_Bug_Box", 32.5, top - 1 + dn)
        G.led_field("cyan_lr", tostring(U.round(speed_value(D.spd_bug))), 5, 21, top - 0.5 + dn)
    end
    if tag then
        spd_protect_tag(tag, top)
    elseif tas_shown then
        if st.valid.tas then
            box_shadow(32.5, top, 65, 18)
            G.pic("TAS_Box", 32.5, top)
            if spd_alive then
                G.led_field("white_lr", tostring(U.round(speed_value(D.tas))), 3, 41, top + 1.5, 0.83)
            else
                -- no airspeed: "TAS ___" (Installation Manual figure 6-4)
                for i = -1, 1 do G.rect(41 + i * 8.5 - 3, top - 5.5, 41 + i * 8.5 + 3, top - 4.5, C.white) end
            end
            if cfg.speed_unit == 0 then stacked("k", "t", 58.5, top - 4.5, C.white) end
        else
            G.fail_flag("TAS", 1, top - 8.5, 64, top + 8.5, 8)
        end
    end
    -- selected altitude: air data only; the heading box below needs only the heading
    if air then
        -- selected altitude (alerting: flash / yellow, Pilot's Guide 2.1.3.2)
        -- deviation alert: digits and bug yellow (figure 2-10); five-digit values
        -- have no room for the "ft" (figures 2-10, 2-14)
        local alert = st.alt_alert_phase == 3
        box_shadow(277, 230.5, 86, 20)
        G.pic(alert and "ALT_Bug_Box_Alert" or "ALT_Bug_Box", 277, 230.5)
        local sel = tostring(U.round(P.alt_value(D.alt_bug)))
        local ndig = #(sel:gsub("%-", ""))  -- digits only: a minus sign does not make five
        -- the art's baked "ft" is covered in meters (and for five digits)
        if ndig >= 5 or P.alt_metric() then G.rect(304, 224, 311, 237, C.black) end
        local blink_off = st.alt_alert_t > 0 and (math.floor(st.alt_alert_t * 2.5) % 2 == 1)
        if not blink_off then
            G.led_field(alert and "yellow_xb" or "cyan_lr", sel, 5, ndig >= 5 and 281 or 278, 231)  -- 281: bolder digits, keep the last 0 off the ft column
        end
        if P.alt_metric() and ndig < 5 then
            alt_unit_cols = alt_unit_cols or { G.hex("95CFDC"), G.hex("E4E137") }
            P.alt_unit(307, 225, alert and alt_unit_cols[2] or alt_unit_cols[1])
        end
    end
    if cfg.show_hdg_box ~= 0 then
        G.pic("HDG_Bug_Box", 99.5, 203.5)
        if st.valid.hdg_mode == "fail" then
            -- no heading reference: dashes on the digits' baseline (AFMS 3-1)
            G.pic("Cyan_Bars_3_dashes", 108, 199.5)
        else
            -- the digits take the bug's colour (magenta selected track, P.bug_kind)
            G.led_field(P.bug_kind(D, st) == "trk" and "magenta_lr" or "cyan_lr", fmt_hdg(D.hdg_bug), 5, 99, 204, 0.9)
        end
    end
end

-----------------------------------------------------------------------------
-- GFC 500 annunciator bar (AP/*.png words)
-----------------------------------------------------------------------------

-- Words without artwork in the style of AP/*.png: bold, 10 px cap height,
-- ink 228.5..238.5 (the art is centred on y 233.5), active green C.green,
-- armed white.
local ap_green
local function ap_text(str, x, col, tight)
    ap_green = ap_green or C.green
    G.rstr_c(G.rfont("bold", 10), str, x, 228.5, col or ap_green, tight)
end

local function word(key, x, fallback, col)
    if not G.pic(key, x, 233.5) and fallback then
        ap_text(fallback, x, col)
    end
end

-- Data the G5 itself has lost (Pilot's Guide 3.3.2.2, 3.3.3.2, 3.3.4.6.1,
-- 3.3.5.4, 3.3.5.8): X-Plane's autopilot never reacts to what the G5's own
-- sensors report, so the G5 applies the rules to what it shows.
--   * "If the information required to compute a flight director mode becomes
--     invalid or unavailable, the flight director automatically reverts to
--     the default mode for that axis" (ROL / PIT), flashing yellow for 10 s
--     (track_flashes). The text names no sensors, so each mode gets the G5
--     data it cannot work without (our reading):
--       HDG   magnetic heading (a magnetometer is installed and its heading
--             is lost; a unit without one never had HDG)
--       TRK   GPS ground track          GPS  GPS reception, navigation data
--       VOR / LOC / BC / GS   navigation data (the selected source stopped
--             sending, g5_fail nav_lost)   GP  GPS reception or navigation data
--       ALT / VS / IAS / FPA   air data (altitude, vertical speed, airspeed;
--             FPA from the vertical speed). PIT, ROL, TO, GA, LVL need only the
--             attitude: without it the flight director is gone altogether
--     VNAV (deviation invalid) and the nav / GS signal losses X-Plane itself
--     shows (hsi_display_*) are handled in track_flashes as before.
--   * "Automatic disengagement ... due to ... invalid sensor data" is a flashing
--     red AP: the autopilot cannot run without the attitude or the air data.
--     Heading is not on this list: its loss only reverts HDG to ROL (above).
-- The modes below are the shown ones; the X-Plane ones stay untouched in
-- P.afcs_modes(D) (no st): the heading sync reads those.
local AIR_VERT = { ALT = true, VS = true, IAS = true, FPA = true, ALTS = true }

-- ALTS capture (Pilot's Guide 3.3.4.2 / 3.3.4.3): nearing the selected
-- altitude the flight director goes into ALTS capture with ALT armed (green
-- ALTS, white ALT), and 50 ft from it into ALT hold. X-Plane has no capture
-- state of its own: it goes from VS / PIT / IAS straight to altitude hold.
-- Our rule, per unit (P.cap, updated every frame on any page by P.update):
--   * enter only on the frame X-Plane goes into altitude hold
--     (altitude_hold_status 2 or altitude_mode 6), with ALTS armed the frame
--     before, on the preselected altitude (alt_hold_is_alt_sel_any = 1;
--     without that dataref: held altitude within CAP.DIAL_TOL_FT of X-Plane's
--     selected altitude) and more than CAP.WINDOW_FT away from it;
--   * stay while X-Plane holds, more than CAP.WINDOW_FT from the target, the
--     held altitude not moved by more than CAP.TARGET_TOL_FT, FD or AP on,
--     not LVL, air data valid, the unit on the PFD / HSI page;
--   * anything else ends it, and only a new entry into altitude hold starts
--     it again (drifting more than 50 ft off later is plain ALT).
-- If X-Plane only goes into altitude hold within 50 ft of the target, there
-- is no capture phase to show: ALT at once.
-- Heights in ft whatever the display unit.
local CAP = {
    -- Pilot's Guide: ALT hold 50 ft from the selected altitude. Whether a
    -- capture phase shows at all depends on X-Plane going into altitude hold
    -- further out (measured in X-Plane 12.4.4: it switches 75 ft from the
    -- target in a VS climb or descent, 84 ft in an IAS descent)
    WINDOW_FT = 50,
    -- our rule: held altitude = selected altitude when sel_any is missing
    -- (measured in X-Plane 12.4.4: the held altitude equals the dial exactly)
    DIAL_TOL_FT = 2,
    -- our rule: the held altitude moved = the target changed (measured in
    -- X-Plane 12.4.4: it stays put during the capture)
    TARGET_TOL_FT = 1,
}
P.cap = { on = false, target = 0, prev_alt_on = false, prev_armed = false }

function P.cap_update(D, st)
    -- (runs from Pfd.update, outside a unit's view_begin: D.alt is X-Plane's
    -- own pilot altitude, the one its altitude hold works on)
    local cap = P.cap
    if st.mode ~= Sys.PFD and st.mode ~= Sys.HSI then
        -- off, booting, configuration mode: start over (coming back in the
        -- middle of a capture shows ALT)
        cap.on, cap.prev_alt_on, cap.prev_armed = false, false, false
        return
    end
    local alt_on = D.alt_hold_status == 2 or D.alt_mode == 6
    -- altitude_hold_armed alone: alts_armed is 1 almost always in X-Plane 12.4
    -- (also in PIT), altitude_hold_armed is 1 in VS / IAS and 0 in PIT
    local armed = D.alt_hold_armed ~= 0 or D.alt_hold_status == 1
    local presel
    if D.alt_sel_any ~= nil then
        presel = D.alt_sel_any == 1
    else
        presel = math.abs(D.alt_hold - (D.alt_dial_xp or D.alt_bug)) <= CAP.DIAL_TOL_FT
    end
    if alt_on and not cap.prev_alt_on and cap.prev_armed and presel
        and math.abs(D.alt - D.alt_hold) > CAP.WINDOW_FT then
        cap.on, cap.target = true, D.alt_hold
    end
    if cap.on and not (alt_on and math.abs(D.alt - cap.target) > CAP.WINDOW_FT
        and math.abs(D.alt_hold - cap.target) <= CAP.TARGET_TOL_FT
        and D.ap_mode >= 1 and not D.lvl and st.valid.air) then
        cap.on = false
    end
    cap.prev_alt_on, cap.prev_armed = alt_on, armed
end

local function lat_data_lost(lat, st)
    local v = st.valid
    if lat == "HDG" then return v.hdg_flag == true
    elseif lat == "TRK" then return not v.gps
    elseif lat == "GPS" then return not v.gps or st.nav_lost == true
    elseif lat == "VOR" or lat == "LOC" or lat == "BC" then return st.nav_lost == true end
    return false
end

local function vert_data_lost(vert, st)
    local v = st.valid
    if AIR_VERT[vert] then return not v.air
    elseif vert == "GS" then return st.nav_lost == true
    elseif vert == "GP" then return not v.gps or st.nav_lost == true end
    return false
end

-- m (from P.afcs_modes) -> what the G5 shows: lost modes revert (m.lat_lost /
-- m.vert_lost tell track_flashes why), an autopilot cut by invalid sensors
-- is not engaged any more (m.ap_cut: the red alert, abnormal in track_flashes)
local function apply_data_loss(m, st)
    local v = st.valid
    if m.ap and (not v.att or not v.air) then
        m.ap, m.ap_cut = false, true
    end
    if lat_data_lost(m.lat, st) then
        m.lat, m.lat_lost = "ROL", true
    end
    if vert_data_lost(m.vert, st) then
        m.vert, m.vert_lost = "PIT", true
        m.ref, m.ref_unit = nil, nil
    end
end

-- Mode decoding (pure: D -> modes), from X-Plane's per-mode status datarefs
-- (0 off / 1 armed / 2 active) with the mode enums as a fallback. Words as
-- annunciated by the G5 (Pilot's Guide tables 3-4 .. 3-9). With the unit's
-- state st the modes are the shown ones (data the G5 has lost: apply_data_loss).
function P.afcs_modes(D, st)
    local m = {}
    local gps = D.hsi_src == 2
    local loc = loc_tuned(D)
    local function navword() return gps and "GPS" or (loc and "LOC" or "VOR") end
    local ground = (D.on_ground or 0) ~= 0

    -- lateral. A VOR / LOC is only captured with a valid deviation: X-Plane's
    -- S-TEC reports NAV captured at once even with "NO LOC"; the GFC 500
    -- shows it armed (white) over ROL until the needle is alive (real-unit
    -- video).
    local nav_on = D.nav_status == 2 or D.apr_status == 2
    local nav_live = gps or D.hsi_show_h ~= 0
    if D.toga_lat_status == 2 or D.hdg_mode == 10 then m.lat = ground and "TO" or "GA"
    elseif D.bc_status == 2 then m.lat = "BC"
    elseif D.gpss_status == 2 or D.hdg_mode == 13 then m.lat = "GPS"
    elseif nav_on and nav_live then m.lat = navword()
    elseif D.track_status == 2 or D.hdg_mode == 18 then m.lat = "TRK"
    elseif D.hdg_status == 2 or D.hdg_hold_status == 2 or D.hdg_mode == 1 or D.hdg_mode == 14 then m.lat = "HDG"
    else m.lat = "ROL" end
    if D.bc_status == 1 then m.lat_armed = "BC"
    elseif D.gpss_status == 1 then m.lat_armed = "GPS"
    elseif D.nav_status == 1 or D.apr_status == 1 or (nav_on and not nav_live) then m.lat_armed = navword() end
    if m.lat_armed == m.lat then m.lat_armed = nil end

    -- vertical, with its reference
    if D.toga_status == 2 or D.alt_mode == 10 then m.vert = ground and "TO" or "GA"
    elseif (D.gs_status == 2 or D.alt_mode == 8) and D.hsi_show_v ~= 0 then m.vert = gps and "GP" or "GS"
    elseif D.vnav_status == 2 or D.alt_mode == 9 then m.vert = "VNAV"   -- PG 3.3.4: "VNAV" (was "VNV" until 2026-11-12)
    elseif D.alt_hold_status == 2 or D.alt_mode == 6 then
        m.vert = "ALT"
        -- the held altitude, not the bug (ft to the 10, m to the 1)
        m.ref = P.alt_metric() and tostring(U.round(P.alt_value(D.alt_hold)))
            or tostring(U.round(D.alt_hold / 10) * 10)
        m.ref_unit = "alt"
    elseif D.vvi_status == 2 or D.alt_mode == 4 then
        m.vert = "VS"
        m.ref = P.vs_text(D.vs_bug)
    elseif D.speed_status == 2 or D.alt_mode == 5 then
        m.vert = "IAS"
        m.ref = tostring(U.round(speed_value(D.spd_bug)))
        -- stacked unit like "ft" (real unit: "IAS 61kt")
        m.ref_unit = ({ [0] = { "k", "t" }, [1] = { "m", "h" }, [2] = { "k", "h" } })[cfg.speed_unit] or { "k", "t" }
    elseif D.fpa_status == 2 or D.alt_mode == 19 then
        m.vert = "FPA"
        m.ref = string.format("%+.1f", D.fpa)
    else m.vert = "PIT" end
    -- armed vertical words, up to two (real unit after APPR: "PIT GS ALTS"):
    -- the approach glideslope / glidepath, then one of ALTV / VNAV / ALTS.
    -- GS arms with an approach on a VOR / LOC source (X-Plane's S-TEC only
    -- reports approach_status) when the localizer is an ILS (P.nav_ils: not a
    -- localizer-only station, which has no glideslope), or from X-Plane's glideslope_status 1.
    local gs_active = m.vert == "GS" or m.vert == "GP"
    local gs_armed = not gs_active and (D.gs_status == 1 or D.gs_armed ~= 0
        or (D.apr_status ~= 0 and (gps or (loc and P.nav_ils(D)))) or ((D.gs_status == 2 or D.alt_mode == 8) and D.hsi_show_v == 0))
    -- GP (GPS source) only with evidence that the approach has a glidepath
    -- (Pilot's Guide 3.3.4.7: LPV, LP+V, LNAV/VNAV, LNAV+V; an LNAV approach
    -- has none). Our rule, positive evidence only: X-Plane's own GPS arms the
    -- glideslope on any APPR, so glideslope_status 1 alone is no evidence.
    -- Evidence: gps_has_glideslope, a vertical deviation shown, or a CDI phase
    -- with vertical guidance (8 LNAV+V, 9 L/VNAV, 11 LPV, 12 LP+V); none
    -- while NO GP is up. VOR / LOC (GS) unchanged.
    if gs_armed and gps then
        local c = D.gps_cdi
        gs_armed = (D.gps_has_gs ~= 0 or D.hsi_show_v ~= 0 or c == 8 or c == 9 or c == 11 or c == 12)
            and not D.no_gp
    end
    local va = {}
    if gs_armed then va[#va + 1] = gps and "GP" or "GS" end
    if D.altv_armed ~= 0 then va[#va + 1] = "ALTV"       -- VNAV target altitude (figure 3-14)
    elseif D.vnav_status == 1 then
        -- the active word is "VNAV" too now: never the same word twice
        if m.vert ~= "VNAV" then va[#va + 1] = "VNAV" end
    elseif (D.alt_armed ~= 0 or D.alt_hold_status == 1) and m.vert ~= "ALT" and not gs_active then
        -- no ALTS while holding an altitude: nothing to capture (real unit,
        -- FD + ALT = "ROL | ALT 660ft"); X-Plane keeps alts_armed set.
        -- No ALTS with GS / GP active either: PG table 3-4 note 1 arms ALTS only
        -- from PIT / VS / IAS / TO / GA / VNAV (GA after GS arms it again)
        va[#va + 1] = "ALTS"
    end
    -- ALTS capture (P.cap, our rule above): shown as green ALTS with ALT
    -- armed, no reference ("ALTS ALT", "ALTS GP ALT" like "PIT GS ALTS").
    -- Only with the unit's state: P.afcs_modes(D) keeps X-Plane's ALT
    if st ~= nil and P.cap.on and m.vert == "ALT" then
        m.vert, m.ref, m.ref_unit = "ALTS", nil, nil
        for i = #va, 1, -1 do va[i] = nil end
        if gs_armed then va[1] = gps and "GP" or "GS" end
        va[#va + 1] = "ALT"
    end
    m.vert_armed, m.vert_armed2 = va[1], va[2]
    -- Level mode (g5_sim Sim.update_lvl): "LVL" in both fields, nothing armed
    -- (real unit: AP + FD + LVL = "LVL | AP | LVL")
    if D.lvl then
        m.lat, m.vert = "LVL", "LVL"
        m.lat_armed, m.vert_armed, m.vert_armed2, m.ref, m.ref_unit = nil, nil, nil, nil, nil
    end
    -- TO / GA are coupled pitch and roll modes: both fields
    if m.vert == "TO" or m.vert == "GA" then m.lat = m.vert end
    if m.lat == "TO" or m.lat == "GA" then m.vert = m.lat end
    m.ap = D.servos_on ~= 0
    m.yd = D.yd_on ~= 0
    if st ~= nil and st.valid ~= nil then apply_data_loss(m, st) end
    return m
end

-- field centres measured on the real unit (figures 2-1, 3-4): lateral armed /
-- active, AP, YD, vertical active, its reference, vertical armed
local X_LAT_ARMED, X_LAT, X_AP, X_YD, X_VERT, X_REF, X_ARMED = 29, 73, 118.5, 144.5, 190, 240, 289
local ART_G = { ROL = "AP/ROL_G", HDG = "AP/HDG_G", TRK = "AP/TRK_G", GPS = "AP/GPS_G", LOC = "AP/LOC_G",
    PIT = "AP/PIT_G", ALT = "AP/ALT_G", VS = "AP/VS_G", IAS = "AP/IAS_G", GS = "AP/GS_G", GP = "AP/GP_G",
    AP = "AP/AP_G", YD = "AP/YD_G" }
local ART_W = { GPS = "AP/GPS", ALTS = "AP/ALTS", VNAV = "AP/VNAV" }

local afcs_col
local function afcs_colors()
    if afcs_col then return afcs_col end
    afcs_col = {
        green = C.green, dark = G.hex("101010"), red = G.hex("E01010"),
        yellow = G.hex("F0E000"), white = C.white, black = C.black,
    }
    return afcs_col
end

-- one annunciation word. style: "active" (green), "armed" (white),
-- "reverse" (green box, dark text: automatic transition), "caution" (yellow
-- text: mode lost), "box" (fg on a bg box: AFCS / AP / PFT / PTRIM).
-- Boxes fill the bar's black inside, y 228..239: AP_Bar (14 px, centred on
-- 233.5) has its grey frame lines on 226.5..227.5 and 239.5..240.5, so a box
-- reaching 227 / 240 covered them and hung out of the bar (user report
-- 2026-11-24, the red AP alert).
-- a word sprite centred on (x, 233.5) with its corner snapped to whole
-- pixels: centred on a half pixel (AP at x 118.5, all 10 px tall words at
-- y 233.5) X-Plane filters it across two pixels and it looks squashed
-- (user report: AP flat next to PIT)
local function bar_pic(key, x, tint)
    local s = G.size[key]
    if s == nil then return false end
    local x0 = math.floor(x - s[1] / 2 + 0.5)
    local y0 = math.floor(233.5 - s[2] / 2 + 0.5)
    return G.image(key, x0, y0, x0 + s[1], y0 + s[2], tint)
end

local function afcs_word(w, x, style, fg, bg)
    local c = afcs_colors()
    local half = #w * 3.6 + 3
    if style == "active" then
        -- no green art for VNAV: the white word's art tinted in the active green
        -- (the AP/*_G files are the white art recoloured to C.green)
        if not (ART_G[w] and bar_pic(ART_G[w], x))
            and not (ART_W[w] and bar_pic(ART_W[w], x, c.green)) then
            ap_text(w, x, c.green)
        end
    elseif style == "armed" then
        -- fg = optional alpha 0..1 (ALTS fades in, see alts_alpha)
        local a = fg or 1
        if a <= 0 then return end
        if not (ART_W[w] and bar_pic(ART_W[w], x, a < 1 and G.white_alpha(a) or nil)) then
            ap_text(w, x, a < 1 and G.white_alpha(a) or c.white)
        end
    elseif style == "reverse" then
        G.rect(x - half, 228, x + half, 239, c.green)
        ap_text(w, x, c.dark, -1)   -- boxed words: no letter spacing, the box is sized to the old width
    elseif style == "caution" then
        ap_text(w, x, c.yellow)
    elseif style == "box" then
        G.rect(x - half, 228, x + half, 239, bg)
        ap_text(w, x, fg, -1)
    end
end

-- transition / reversion flashes and the disconnect alerts (Pilot's Guide
-- 3.3.2.2, 3.3.3.2): timers on the unit's clock (simulator time)
local fl = { lat = nil, lat_armed = nil, vert = nil, vert_armed = nil, ap = false, yd = false,
    lat_until = 0, lat_style = nil, vert_until = 0, vert_style = nil,
    disc_start = 0, disc_until = 0, disc_abnormal = false, yd_start = 0, yd_until = 0, cut = false }

-- Normal AP / YD disconnect, measured on a G5 8.60 with a GFC 500 (video
-- at 30 fps): 3 cycles of 1 s, each
-- 2/3 s black word on a yellow box, then 1/3 s yellow word without the box;
-- it starts on the box. The abnormal (red) AP alert keeps 10 s.
local DISC_NORMAL_S, DISC_ABNORMAL_S, DISC_CYCLE_S, DISC_BOX_FRAC = 3, 10, 1, 2 / 3
local NAV_LAT = { GPS = true, VOR = true, LOC = true, BC = true }
local NAV_VERT = { GS = true, GP = true, VNAV = true }

local function track_flashes(m, D, st)
    local now = st.clock or 0
    -- the unit was not on the PFD page (other page, off, configuration
    -- mode) or the clock restarted (new flight): start from the current
    -- modes, no alerts. (Not time based: a long frame, e.g. a screenshot,
    -- must not cancel a running alert.)
    if fl.seen == nil or now < fl.seen or fl.reseed then
        fl.reseed = false
        fl.lat, fl.vert, fl.ap, fl.yd = nil, nil, m.ap, m.yd
        fl.lat_until, fl.vert_until, fl.disc_until, fl.yd_until = 0, 0, 0, 0
    end
    fl.seen = now
    if fl.lat ~= nil and m.lat ~= fl.lat then
        if fl.lat_lost and not m.lat_lost then
            -- the data is back: X-Plane's mode is shown again, not a new mode
            fl.lat_until = 0
        elseif m.lat == fl.lat_armed then
            fl.lat_until, fl.lat_style = now + 10, "reverse"
        elseif m.lat == "ROL" and ((NAV_LAT[fl.lat] and D.hsi_show_h == 0) or m.lat_lost) then
            -- the mode's data is gone (X-Plane dropped the nav mode, or the G5's
            -- own heading / GPS / air data / navigation data: apply_data_loss)
            fl.lat_until, fl.lat_style = now + 10, "caution"
        else
            fl.lat_until = 0
        end
    end
    if fl.vert ~= nil and m.vert ~= fl.vert then
        local was = function(w) return fl.vert_armed == w or fl.vert_armed2 == w end
        -- ALT entered any way (capture, the ALT key, Higher / Lower Alt) starts
        -- with the green box (real unit)
        if fl.vert_lost and not m.vert_lost then
            -- the data is back: X-Plane's mode is shown again, not a new mode (no ALT box)
            fl.vert_until = 0
        elseif m.vert == fl.vert_armed or was(m.vert) or m.vert == "ALT" then
            fl.vert_until, fl.vert_style = now + 10, "reverse"
        elseif m.vert == "PIT" and ((NAV_VERT[fl.vert] and D.hsi_show_v == 0) or m.vert_lost) then
            fl.vert_until, fl.vert_style = now + 10, "caution"
        else
            fl.vert_until = 0
        end
    end
    if fl.ap and not m.ap then
        -- autopilot off: normal (pilot) or abnormal (failure / no power /
        -- the G5's own attitude or air data invalid: m.ap_cut, PG 3.3.2.2)
        fl.disc_abnormal = D.otto_fail_warn ~= 0 or D.otto_failed or D.servos_failed or D.ap_has_power == 0
            or m.ap_cut == true
        fl.disc_start = now
        fl.disc_until = now + (fl.disc_abnormal and DISC_ABNORMAL_S or DISC_NORMAL_S)
    elseif m.ap then
        fl.disc_until = 0
    end
    -- yaw damper off: the same yellow alert in the YD field; YD back on ends it
    if fl.yd and not m.yd then
        fl.yd_start, fl.yd_until = now, now + DISC_NORMAL_S
    elseif m.yd then
        fl.yd_until = 0
    end
    fl.lat, fl.lat_armed, fl.vert, fl.vert_armed, fl.ap, fl.yd = m.lat, m.lat_armed, m.vert, m.vert_armed, m.ap, m.yd
    fl.vert_armed2 = m.vert_armed2
    fl.lat_lost, fl.vert_lost = m.lat_lost == true, m.vert_lost == true
    fl.cut = m.ap_cut == true       -- AP cut by the G5's own invalid sensors (the cue turns hollow)
end

P.fl = fl   -- flash state (test-only)

-- autopilot disconnect alert: 0 none, 1 normal (yellow), 2 abnormal (red)
function P.disc_alert(st)
    if (st.clock or 0) >= fl.disc_until then return 0 end
    return fl.disc_abnormal and 2 or 1
end

-- A newly armed ALTS shows after ALTS_DELAY_S and fades in over ALTS_FADE_S
-- (real unit: FD on, AP off from LVL: "ALTS" comes up ~0.3..0.5 s after
-- the active modes, fading in)
local ALTS_DELAY_S, ALTS_FADE_S = 0.5, 0.2
local alts_since = nil

local function alts_alpha(st)
    if alts_since == nil then return 1 end
    local age = (st.clock or 0) - alts_since
    return U.clamp((age - ALTS_DELAY_S) / ALTS_FADE_S, 0, 1)
end

function P.track_afcs(D, st)
    local m = P.afcs_modes(D, st)
    track_flashes(m, D, st)
    if m.vert_armed == "ALTS" or m.vert_armed2 == "ALTS" then
        alts_since = alts_since or (st.clock or 0)
    else
        alts_since = nil
    end
end

local function flashing(until_t, st)
    local now = st.clock or 0
    return now < until_t, U.blink(now, 1)
end

-- normal disconnect alert: running?, box phase? (from the alert's start)
local function disc_phase(start, until_t, st)
    local now = st.clock or 0
    if now >= until_t then return false, false end
    return true, ((now - start) % DISC_CYCLE_S) < DISC_CYCLE_S * DISC_BOX_FRAC
end

local function ap_bar(D, st, gfc, show_modes, m)
    -- 320 px art on x 0..320 (at 159.5 a half column of sky showed on the right)
    G.pic("AP/AP_Bar", 160, 233.5)
    local c = afcs_colors()

    if show_modes then
        if m.lat_armed then afcs_word(m.lat_armed, X_LAT_ARMED, "armed") end
        local on, phase = flashing(fl.lat_until, st)
        if on and fl.lat_style == "reverse" then
            afcs_word(m.lat, X_LAT, phase and "reverse" or "active")
        elseif on and fl.lat_style == "caution" then
            if phase then afcs_word(m.lat, X_LAT, "caution") end
        else
            afcs_word(m.lat, X_LAT, "active")
        end
        on, phase = flashing(fl.vert_until, st)
        if on and fl.vert_style == "reverse" then
            afcs_word(m.vert, X_VERT, phase and "reverse" or "active")
        elseif on and fl.vert_style == "caution" then
            if phase then afcs_word(m.vert, X_VERT, "caution") end
        else
            afcs_word(m.vert, X_VERT, "active")
        end
        if m.ref then
            local fs = G.rfont("bold", 10)
            G.rstr_c(fs, m.ref, X_REF, 228.5, c.green)
            if m.ref_unit == "alt" then
                P.alt_unit(X_REF + #m.ref * 3.8 + 4, 228.5, c.green, 4)
            elseif m.ref_unit then
                stacked(m.ref_unit[1], m.ref_unit[2], X_REF + #m.ref * 3.8 + 4, 228.5, c.green, 4)
            end
        end
        -- the armed word takes the reference's place when there is none
        -- ("PIT ALTS", figure 3-9) and the far field otherwise ("VS +500 ALTS")
        if m.vert_armed then
            if m.ref then
                afcs_word(m.vert_armed, X_ARMED, "armed", m.vert_armed == "ALTS" and alts_alpha(st) or nil)
            else
                afcs_word(m.vert_armed, X_REF, "armed", m.vert_armed == "ALTS" and alts_alpha(st) or nil)
                if m.vert_armed2 then
                    afcs_word(m.vert_armed2, X_ARMED, "armed", m.vert_armed2 == "ALTS" and alts_alpha(st) or nil)
                end
            end
        end
    end

    -- AP field (Pilot's Guide table 3-12): failures, preflight test, disconnect, engaged
    local up = st.up_t or 99
    -- preflight test: the provider's ap_pft (0 none, 1 running, 2 failed), the
    -- same on every unit; without it this unit times it from its own boot
    local pft = P.Esp and P.Esp.pic.pft
    if D.otto_failed then
        afcs_word("AFCS", X_AP, "box", c.white, c.red)
    elseif D.servos_failed or D.ap_has_power == 0 or pft == 2 then
        -- AP not available (servos failed, no autopilot power, preflight test
        -- failed): yellow + red X
        afcs_word("AP", X_AP, "caution")
        G.red_x(X_AP - 9, 228, X_AP + 9, 239, 2, c.red)
    elseif pft == 1 or (pft == nil and gfc and up < cfg.afcs_pft_s) then
        afcs_word("PFT", X_AP, "box", c.black, c.white)
    elseif fl.disc_abnormal then
        local on, phase = flashing(fl.disc_until, st)
        if on then
            if phase then afcs_word("AP", X_AP, "box", c.red, c.black) end
        elseif m.ap then
            afcs_word("AP", X_AP, "active")
        end
    else
        local on, box = disc_phase(fl.disc_start, fl.disc_until, st)
        if on then
            afcs_word("AP", X_AP, box and "box" or "caution", c.black, c.yellow)
        elseif m.ap then
            afcs_word("AP", X_AP, "active")
        end
    end
    if D.trim_fail ~= 0 then
        -- beside the red AFCS box (right edge 136), not over it
        afcs_word("PTRIM", X_YD + (D.otto_failed and 13 or 9), "box", c.white, c.red)
    elseif D.otto_failed then
        -- the red AFCS flag says the autopilot has failed (Pilot's Guide table 3-11:
        -- autopilot and trim inoperative): no YD field next to it
    elseif D.servos_failed or D.ap_has_power == 0 or D.yd_failed then
        -- YD not available (servos failed / no AP power): yellow + red X
        afcs_word("YD", X_YD, "caution")
        G.red_x(X_YD - 9, 228, X_YD + 9, 239, 2, c.red)
    else
        local on, box = disc_phase(fl.yd_start, fl.yd_until, st)
        if on then
            afcs_word("YD", X_YD, box and "box" or "caution", c.black, c.yellow)
        elseif m.yd then
            afcs_word("YD", X_YD, "active")
        end
    end
end

-- TRIM UP / TRIM DOWN (Pilot's Guide 3.4.1, figures 3-21 / 3-22): black on
-- yellow, centred below the aircraft symbol.
-- X-Plane's autopilot_trim_up / _down annunciators chatter in level flight
-- (both within a second; user report) and are lit whenever autotrim runs, but
-- the real alert (PG 3.4.1) means the AP has run out of elevator authority.
-- QA 2026-12-02, rule measured in the sim (_work/qa_fix_2026-12-02/sim): X-Plane
-- puts the annunciator OUT once the trim reaches the stop (~0.99), so it is lit
-- beyond 0.9 for only ~2 s. A direction therefore counts while the AP is on,
-- elevator_trim is at / beyond P.TRIM_STOP in that direction AND the annunciator
-- is lit now or was lit within P.TRIM_MEMORY_S. Each direction is integrated
-- every frame (P.update, simulator time): +dt while it counts, -dt while not,
-- kept in 0..P.TRIM_MAX_S; shown from P.TRIM_ON_S, hidden again below
-- P.TRIM_OFF_S. Once shown it stays (counts) while the trim stays beyond the
-- stop and the AP is on, even with the annunciator dark; it fades 0.5 s after
-- the trim comes back inside the stop, and goes at once when the AP is off
-- (servos_on, the AP field's own signal).
--   P.TRIM_UP_SIGN  sign of elevator_trim at the stop that "TRIM UP" asks for:
--                   +1 (confirmed in the sim 2026-12-02: TRIM UP lit while the
--                   trim runs +, nose-up); -1 would flip both directions.
-- (state lives on P: the file is near LuaJIT's 200 top-level-local limit)
P.TRIM_STOP, P.TRIM_UP_SIGN, P.TRIM_MEMORY_S = 0.9, 1, 3.0
P.TRIM_ON_S, P.TRIM_OFF_S, P.TRIM_MAX_S = 1.0, 0.5, 1.0
function P.trim_update(D, st, dt)
    local t = st.trim
    if t == nil or st.mode < Sys.PFD then
        t = { up = 0, dn = 0, shown = nil, mem_up = 1e9, mem_dn = 1e9 }
        st.trim = t
    end
    dt = U.clamp(dt or 0, 0, 0.5)
    local ap = D.servos_on ~= 0
    local et = (D.elev_trim or 0) * P.TRIM_UP_SIGN          -- > 0: toward the "TRIM UP" stop
    t.mem_up = (D.trim_up ~= 0) and 0 or math.min(t.mem_up + dt, 1e9)
    t.mem_dn = (D.trim_down ~= 0) and 0 or math.min(t.mem_dn + dt, 1e9)
    local up_ok = ap and et >= P.TRIM_STOP and (t.mem_up <= P.TRIM_MEMORY_S or t.shown == "up")
    local dn_ok = ap and et <= -P.TRIM_STOP and (t.mem_dn <= P.TRIM_MEMORY_S or t.shown == "dn")
    if not ap then t.up, t.dn, t.shown, t.mem_up, t.mem_dn = 0, 0, nil, 1e9, 1e9 end   -- AP off: forget it all
    t.up = U.clamp(t.up + (up_ok and dt or -dt), 0, P.TRIM_MAX_S)
    t.dn = U.clamp(t.dn + (dn_ok and dt or -dt), 0, P.TRIM_MAX_S)
    if t.shown == "up" and t.up < P.TRIM_OFF_S then t.shown = nil end
    if t.shown == "dn" and t.dn < P.TRIM_OFF_S then t.shown = nil end
    if t.shown == nil then
        if t.up >= P.TRIM_ON_S and t.up >= t.dn then t.shown = "up"
        elseif t.dn >= P.TRIM_ON_S then t.shown = "dn" end
    end
end

local function trim_alert(D, st)
    local shown = st.trim and st.trim.shown
    if shown == nil then return end
    local c = afcs_colors()
    G.rect(109, 62, 209, 79, c.yellow)
    G.rstr_c(G.rfont("bold", 10), (shown == "up") and "TRIM UP" or "TRIM DOWN", 159, 65.5, c.black)
end

-----------------------------------------------------------------------------

-- The AFCS status bar is up (and everything above the bottom row moved down,
-- see ARC_STEP) once the flight director is on; the AP field only fills when
-- the autopilot is engaged (Pilot's Guide 3.2.6). With a GFC 500 the status
-- box stays as an empty bar when AP and FD are off (figure 3-25, AFMS 7-1);
-- with another autopilot it shows while the flight director is on. No FD
-- modes without a valid attitude (3.3.3.2). Returns: bar up, FD modes shown.
-- Also asked by P.update (the transition runs there), with the gfc flag of
-- the last draw.
function P.bar_wanted(D, st, gfc)
    local fd_on = D.ap_mode > 0 and st.valid.att
    -- mode changes are tracked in P.update (sim time, every frame on the PFD
    -- page), so a disconnect that also turns the flight director off still
    -- gets its AP alert: the bar stays up for it
    local alert = (st.clock or 0) < math.max(fl.disc_until, fl.yd_until)
    -- the yaw damper alone also brings the bar up, showing only "YD" (real
    -- unit: FD and AP off, YD on)
    local yd_alone = D.yd_on ~= 0
    -- the provider's preflight test (ap_pft 1 running, 2 failed) needs the AP
    -- field even with the flight director off and an analog autopilot
    local pft = P.Esp and P.Esp.pic.pft
    local pft_up = pft == 1 or pft == 2
    local disp = cfg.show_ap_bar ~= 0 and (fd_on or alert or yd_alone or pft_up or (gfc and cfg.ap_bar_reserved ~= 0))
    return disp, fd_on
end

-- "HDG SYNC" while Heading Bug Auto Sync Mode runs (Pilot's Guide Rev M 3.3.5.2.1,
-- figure 3-19): a dark box above and to the left of the attitude indicator, right
-- of the TAS box and just under the heading tape ("HDG" white, "SYNC" cyan, the
-- bug's colour). Measured on the figure: 65 x 12 px, x 70..135, 6 px below the
-- tape's lower edge (`low`, P.draw)
local function hdg_sync_tag(low)
    local top = low - 6
    G.rect(70, top - 12, 135, top, G.black_alpha(0.85))
    G.box(70.5, top - 11.5, 134.5, top - 0.5, G.white_alpha(0.3), 1)
    local fs = G.rfont("bold", 8)
    G.rstr_c(fs, "HDG", 83, top - 10, C.white)
    G.rstr_c(fs, "SYNC", 118, top - 10, C.cyan)
end

function P.draw(D, st, gfc)
    oat_on = st.valid.air ~= false
    local modes = P.afcs_modes(D, st)
    local disp, fd_on = P.bar_wanted(D, st, gfc)
    bar_gfc = gfc
    bar_target = disp and 1 or 0
    if bar_snap then bar_v, bar_snap = bar_target, false end
    -- levels (see ARC_STEP): bar and heading tape, each 0..1
    local bar_e = bar_v * bar_v * (3 - 2 * bar_v)
    local hdg_e = 1 - (1 - hdg_vis) * (1 - hdg_vis)   -- as heading_tape slides it
    local sb = math.floor(BAR_H * bar_e + 0.5)          -- bar / top row offset
    -- bottom of the lowest element (240 with neither); the art has it at 216
    local hdg_h = math.max(0, HDG_H - HDG_SLIDE * (1 - hdg_e))
    local low = math.floor(240 - sb - hdg_h + 0.5)
    -- bar alone (ALIGNING with a GFC 500): the full-size arc (R 91.4, as
    -- with nothing up), centre only ~3 px above the bar + heading tape
    -- layout, so its zero mark stands clear of the bar (real-unit
    -- video, same rectification). The other
    -- three layouts are unchanged: k = -7 / 0 / +7, yoff = low - 216 + k.
    local k = math.floor(ARC_STEP * (hdg_e + bar_e * hdg_e) + 0.5) - ARC_STEP
    local alone = math.floor(ARC_STEP * bar_e * (1 - hdg_e) + 0.5)
    yoff, arc_k = low - 216 + k - alone, k

    -- the red "AFCS" flag (autopilot / flight director failed, rel_otto; drawn
    -- in the AP field whenever the bar is up): Pilot's Guide, the flight
    -- director is not available then, so neither its cue nor its modes show.
    -- Only while the flag is drawn: with no bar (show_ap_bar = 0) nothing
    -- changes.
    local afcs_flag = D.otto_failed and sb > 0
    if afcs_flag then fd_on = false end

    -- attitude, tapes and readouts by yoff; the top row with the bar
    local air = st.valid.air
    G.push()
    G.translate(0, yoff)
    attitude(D, st, not afcs_flag)
    if air then vsi(D, st) end
    G.pop()
    G.push()
    G.translate(0, -sb)
    heading_tape(D, st)
    G.pop()
    G.push()
    G.translate(0, yoff)
    if air then
        speed_tape(D, st, gfc)
        altitude_tape(D, st)
        readouts(D, st)
    else
        air_fail()
    end
    vdi(D, st)
    if st.valid.att then trim_alert(D, st) end
    G.pop()
    G.push()
    G.translate(0, -sb)
    boxes_top(D, st, gfc)
    G.pop()
    yoff, arc_k = 0, 0

    -- rate of turn and slip come from the AHRS (AFMS: not available with
    -- an attitude failure)
    if st.valid.att then slip_turn(D) end
    cdi_pfd(D)
    boxes_bottom(D, st)
    if st.hdg_sync and st.valid.att then hdg_sync_tag(low) end
    -- "ESP / OFF" (real-unit video): ESP switched off while the
    -- autopilot is off (with the AP on ESP is not available anyway); stacked,
    -- between the CDI and the baro / VS boxes (drawn after them)
    local E = P.Esp
    if E ~= nil and E.usable() and not E.enabled and D.servos_on == 0 and P.esp_att_ok(st) then
        local fs = G.rfont("bold", 7)
        -- dark drop shadow (real unit): black copy 1 px down-right, then a
        -- softer one 1 px further
        local sh1, sh2 = G.black_alpha(0.85), G.black_alpha(0.4)
        for _, o in ipairs({ { 2, -2, sh2 }, { 1, -1, sh1 } }) do
            G.rstr_c(fs, "ESP", 225 + o[1], 40 + o[2], o[3])
            G.rstr_c(fs, "OFF", 225 + o[1], 30 + o[2], o[3])
        end
        G.rstr_c(fs, "ESP", 225, 40, C.white)
        G.rstr_c(fs, "OFF", 225, 30, C.white)
    end
    if sb > 0 then
        -- slides in from above with the top row
        G.push()
        G.translate(0, BAR_H - sb)
        ap_bar(D, st, gfc, fd_on, modes)
        G.pop()
    end
end

return P
