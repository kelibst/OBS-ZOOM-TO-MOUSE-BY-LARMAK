-- OBS Zoom to Mouse v3.4
-- Added incremental zoom out hotkey

local obs = obslua
local ffi = require("ffi")
local VERSION = "3.4"

-- Configuration
local source_name = ""
local zoom_value = 2.0
local follow_speed = 0.25
local auto_follow = true
local follow_outside_bounds = true
local debug_mode = true
local zoom_increment = 0.5  -- How much to increase/decrease zoom each time
local pan_margin = 0.15     -- % of visible area as lazy-pan dead zone (0 = always center, 0.45 = very lazy)

-- Internal state
local source = nil
local sceneitem = nil
local is_zoomed = false
local is_following = false
local timer_active = false
local hotkey_zoom_in = nil
local hotkey_zoom_in_more = nil
local hotkey_zoom_out_more = nil  -- NEW: Incremental zoom out hotkey
local hotkey_zoom_out = nil
local hotkey_follow = nil
local original_pos = {x = 0, y = 0}
local original_scale = {x = 1.0, y = 1.0}
local original_bounds = {type = 0, x = 0, y = 0}
local source_size = {width = 0, height = 0}
local current_zoom_level = 1.0  -- Track current zoom level
local viewport_x = 0           -- Current viewport top-left in source coords (lazy pan)
local viewport_y = 0

-- Mouse tracking
local win_point = nil

-- Platform-specific mouse handling
if ffi.os == "Windows" then
    ffi.cdef[[
        typedef struct {
            long x;
            long y;
        } POINT;
        int GetCursorPos(POINT*);
    ]]
    win_point = ffi.new("POINT")
end

-- Helper functions
function log(msg)
    if debug_mode then
        obs.script_log(obs.LOG_INFO, "[ZoomMouse] " .. msg)
    end
end

function lerp(a, b, t)
    return a + (b - a) * t
end

function clamp(value, min, max)
    return math.max(min, math.min(max, value))
end

function get_mouse_position()
    local x, y = 0, 0
    
    if ffi.os == "Windows" and win_point then
        if ffi.C.GetCursorPos(win_point) ~= 0 then
            x = win_point.x
            y = win_point.y
        end
    else
        x = 960
        y = 540
    end
    
    return {x = x, y = y}
end

-- Get scene item from source name
function get_sceneitem_from_source(name)
    if not name or name == "" then
        return nil
    end
    
    local scene_source = obs.obs_frontend_get_current_scene()
    if not scene_source then
        return nil
    end
    
    local scene = obs.obs_scene_from_source(scene_source)
    local found_item = obs.obs_scene_find_source(scene, name)
    
    if found_item then
        obs.obs_sceneitem_addref(found_item)
    end
    
    obs.obs_source_release(scene_source)
    return found_item
end

-- Get source display size (what's actually shown)
function get_source_display_size()
    if not source then return 0, 0 end
    
    local width, height = source_size.width, source_size.height
    
    -- If bounds are set, use bounds size
    if original_bounds.type ~= obs.OBS_BOUNDS_NONE then
        width = original_bounds.x
        height = original_bounds.y
    else
        -- Otherwise use scaled size
        width = width * original_scale.x
        height = height * original_scale.y
    end
    
    return width, height
end

-- Source management
function update_source()
    log("Updating source... Current: " .. tostring(source_name))
    
    -- Release old sceneitem
    if sceneitem then
        obs.obs_sceneitem_release(sceneitem)
        sceneitem = nil
    end
    
    -- Release old source
    if source then
        obs.obs_source_release(source)
        source = nil
    end
    
    -- Reset state
    is_zoomed = false
    is_following = false
    stop_timer_safe()
    original_pos = {x = 0, y = 0}
    original_scale = {x = 1.0, y = 1.0}
    original_bounds = {type = obs.OBS_BOUNDS_NONE, x = 0, y = 0}
    source_size = {width = 0, height = 0}
    current_zoom_level = 1.0
    viewport_x = 0
    viewport_y = 0

    -- Get new source and sceneitem
    if source_name and source_name ~= "" and source_name ~= "<None>" then
        source = obs.obs_get_source_by_name(source_name)
        sceneitem = get_sceneitem_from_source(source_name)
        
        if source and sceneitem then
            local source_type = obs.obs_source_get_id(source)
            source_size.width = obs.obs_source_get_width(source)
            source_size.height = obs.obs_source_get_height(source)
            
            -- Get original position and scale
            local pos = obs.vec2()
            local scale = obs.vec2()
            
            local success = pcall(function()
                obs.obs_sceneitem_get_pos(sceneitem, pos)
                obs.obs_sceneitem_get_scale(sceneitem, scale)
            end)
            
            if success then
                original_pos.x = pos.x
                original_pos.y = pos.y
                original_scale.x = scale.x
                original_scale.y = scale.y
            else
                log("WARNING: Could not get scene item transform")
            end
            
            -- Get bounds type
            original_bounds.type = obs.obs_sceneitem_get_bounds_type(sceneitem)
            
            -- Get bounds size if bounds are used
            if original_bounds.type ~= obs.OBS_BOUNDS_NONE then
                local bounds = obs.vec2()
                if pcall(function() obs.obs_sceneitem_get_bounds(sceneitem, bounds) end) then
                    original_bounds.x = bounds.x
                    original_bounds.y = bounds.y
                end
            end
            
            log(string.format("Source: %s (%s, %dx%d)", 
                source_name, source_type, source_size.width, source_size.height))
            log(string.format("Position: (%.1f, %.1f)", original_pos.x, original_pos.y))
            log(string.format("Scale: (%.3f, %.3f)", original_scale.x, original_scale.y))
        else
            log("ERROR: Could not find source or sceneitem: " .. source_name)
            if source then obs.obs_source_release(source) source = nil end
            if sceneitem then obs.obs_sceneitem_release(sceneitem) sceneitem = nil end
        end
    else
        log("No source selected")
    end
end

-- Calculate zoom transform from a given viewport top-left (vx, vy) in source coords
function calculate_zoom_transform(vx, vy, zoom_level)
    -- Get the size of what's currently displayed
    local display_width, display_height = get_source_display_size()

    if display_width == 0 or display_height == 0 then
        display_width = source_size.width
        display_height = source_size.height
    end

    -- The visible portion of the source at this zoom level
    local visible_width = display_width / zoom_level
    local visible_height = display_height / zoom_level

    local source_x = vx
    local source_y = vy

    -- Clamp if not following outside bounds
    if not follow_outside_bounds then
        source_x = clamp(source_x, 0, display_width - visible_width)
        source_y = clamp(source_y, 0, display_height - visible_height)
    end

    -- To show this area at original size, we need to scale up
    local scale = zoom_level  -- Scale up by zoom level

    -- Calculate new position: original position offset by the source area we're showing
    local pos_x = original_pos.x - (source_x * scale)
    local pos_y = original_pos.y - (source_y * scale)

    return {
        pos_x = pos_x,
        pos_y = pos_y,
        scale_x = scale,
        scale_y = scale,
        source_x = source_x,
        source_y = source_y,
        visible_width = visible_width,
        visible_height = visible_height
    }
end

-- Update viewport_x/y using lazy pan: only move viewport when mouse exits the dead zone
function update_lazy_pan_viewport(mouse_pos, zoom_level)
    local display_width, display_height = get_source_display_size()
    if display_width == 0 or display_height == 0 then
        display_width = source_size.width
        display_height = source_size.height
    end

    local visible_width  = display_width  / zoom_level
    local visible_height = display_height / zoom_level

    local margin_x = pan_margin * visible_width
    local margin_y = pan_margin * visible_height

    -- Push zone boundaries in source coordinates
    local left   = viewport_x + margin_x
    local right  = viewport_x + visible_width  - margin_x
    local top    = viewport_y + margin_y
    local bottom = viewport_y + visible_height - margin_y

    if mouse_pos.x < left then
        viewport_x = mouse_pos.x - margin_x
    elseif mouse_pos.x > right then
        viewport_x = mouse_pos.x - (visible_width - margin_x)
    end

    if mouse_pos.y < top then
        viewport_y = mouse_pos.y - margin_y
    elseif mouse_pos.y > bottom then
        viewport_y = mouse_pos.y - (visible_height - margin_y)
    end

    -- Clamp to valid range
    if not follow_outside_bounds then
        viewport_x = clamp(viewport_x, 0, display_width  - visible_width)
        viewport_y = clamp(viewport_y, 0, display_height - visible_height)
    end
end

-- Apply zoom transform to scene item
function apply_zoom_transform(transform_data)
    if not sceneitem then
        log("ERROR: No sceneitem to apply transform to")
        return false
    end
    
    -- Set position
    local vec2 = obs.vec2()
    vec2.x = transform_data.pos_x
    vec2.y = transform_data.pos_y
    
    local success = pcall(function()
        obs.obs_sceneitem_set_pos(sceneitem, vec2)
    end)
    
    if not success then
        log("ERROR: Failed to set position")
        return false
    end
    
    -- Set scale
    vec2.x = transform_data.scale_x
    vec2.y = transform_data.scale_y
    
    success = pcall(function()
        obs.obs_sceneitem_set_scale(sceneitem, vec2)
    end)
    
    if not success then
        log("ERROR: Failed to set scale")
        return false
    end
    
    log(string.format("Transform applied: pos=(%.1f,%.1f), scale=(%.2f,%.2f)",
        transform_data.pos_x, transform_data.pos_y, transform_data.scale_x, transform_data.scale_y))
    
    return true
end

-- Apply zoom at a specific level
-- init_viewport: if true, center viewport on mouse (used on first zoom-in)
function apply_zoom_at_level(zoom_level, init_viewport)
    if not source or not sceneitem then
        log("ERROR: Source not properly initialized")
        return false
    end

    local mouse_pos = get_mouse_position()

    if init_viewport then
        -- Center viewport on mouse for the initial zoom
        local display_width, display_height = get_source_display_size()
        if display_width == 0 or display_height == 0 then
            display_width = source_size.width
            display_height = source_size.height
        end
        local visible_width  = display_width  / zoom_level
        local visible_height = display_height / zoom_level
        viewport_x = mouse_pos.x - visible_width  / 2
        viewport_y = mouse_pos.y - visible_height / 2
    end

    -- Calculate zoom transform from current viewport position
    local transform_data = calculate_zoom_transform(viewport_x, viewport_y, zoom_level)

    -- Apply transform
    if not apply_zoom_transform(transform_data) then
        log("ERROR: Failed to apply zoom transform!")
        return false
    end

    current_zoom_level = zoom_level
    return true
end

function zoom_in()
    log("=== ZOOM IN STARTED ===")
    
    if not source or not sceneitem then 
        log("ERROR: Source not properly initialized")
        return 
    end
    
    -- If already zoomed, zoom out instead (toggle behavior)
    if is_zoomed then
        log("Already zoomed, zooming out instead")
        zoom_out()
        return
    end
    
    -- Apply zoom at the configured level, centering viewport on mouse
    if not apply_zoom_at_level(zoom_value, true) then
        log("ERROR: Failed to apply zoom!")
        return
    end
    
    -- Update state
    is_zoomed = true
    is_following = auto_follow
    
    if is_following and not timer_active then
        start_timer()
    end
    
    log(string.format("=== ZOOMED IN to %.1fx ===", current_zoom_level))
end

function zoom_in_more()
    log("=== ZOOM IN MORE ===")
    
    if not source or not sceneitem then 
        log("ERROR: Source not properly initialized")
        return 
    end
    
    if not is_zoomed then
        log("Not zoomed yet, zooming in first")
        zoom_in()
        return
    end
    
    -- Increase zoom level
    local new_zoom_level = current_zoom_level + zoom_increment
    
    -- Limit maximum zoom to 5x
    if new_zoom_level > 5.0 then
        new_zoom_level = 5.0
        log("Maximum zoom level reached (5x)")
    end
    
    log(string.format("Increasing zoom from %.1fx to %.1fx", current_zoom_level, new_zoom_level))
    
    -- Apply new zoom level
    if not apply_zoom_at_level(new_zoom_level) then
        log("ERROR: Failed to increase zoom!")
        return
    end
    
    log(string.format("=== ZOOMED IN MORE to %.1fx ===", current_zoom_level))
end

function zoom_out_more()
    log("=== ZOOM OUT MORE ===")
    
    if not source or not sceneitem then 
        log("ERROR: Source not properly initialized")
        return 
    end
    
    if not is_zoomed then
        log("Not currently zoomed in")
        return
    end
    
    -- Decrease zoom level
    local new_zoom_level = current_zoom_level - zoom_increment
    
    -- Don't go below minimum zoom of 1.1x
    if new_zoom_level < 1.1 then
        new_zoom_level = 1.1
        log("Minimum zoom level reached (1.1x)")
    end
    
    log(string.format("Decreasing zoom from %.1fx to %.1fx", current_zoom_level, new_zoom_level))
    
    -- If we're zooming out to near-original (1.1x), just do full zoom out
    if new_zoom_level <= 1.1 then
        log("Zoom level near minimum, performing full zoom out")
        zoom_out()
        return
    end
    
    -- Apply new zoom level
    if not apply_zoom_at_level(new_zoom_level) then
        log("ERROR: Failed to decrease zoom!")
        return
    end
    
    log(string.format("=== ZOOMED OUT MORE to %.1fx ===", current_zoom_level))
end

function zoom_out()
    log("=== ZOOM OUT STARTED ===")
    
    if not sceneitem then
        log("ERROR: No sceneitem")
        return
    end
    
    if not is_zoomed then
        log("Not currently zoomed in")
        return
    end
    
    -- Restore original position
    local vec2 = obs.vec2()
    vec2.x = original_pos.x
    vec2.y = original_pos.y
    
    local success = pcall(function()
        obs.obs_sceneitem_set_pos(sceneitem, vec2)
    end)
    
    if not success then
        log("ERROR: Failed to restore position")
        return
    end
    
    -- Restore original scale
    vec2.x = original_scale.x
    vec2.y = original_scale.y
    
    success = pcall(function()
        obs.obs_sceneitem_set_scale(sceneitem, vec2)
    end)
    
    if not success then
        log("ERROR: Failed to restore scale")
        return
    end
    
    -- Update state
    is_zoomed = false
    is_following = false
    current_zoom_level = 1.0
    viewport_x = 0
    viewport_y = 0

    -- Safe timer stop
    stop_timer_safe()

    log("=== ZOOMED OUT (restored original transform) ===")
end

function toggle_follow()
    log("Toggle follow called")
    if not is_zoomed then 
        log("Cannot follow when not zoomed")
        return 
    end
    
    is_following = not is_following
    
    if is_following and not timer_active then
        start_timer()
    elseif not is_following and timer_active then
        stop_timer_safe()
    end
    
    log("Mouse following: " .. (is_following and "ON" or "OFF"))
end

-- Timer functions for mouse following
function update_follow()
    if not is_following or not is_zoomed or not source or not sceneitem then
        if timer_active then
            stop_timer_safe()
        end
        return
    end

    -- Get mouse position and update viewport via lazy pan
    local mouse_pos = get_mouse_position()
    update_lazy_pan_viewport(mouse_pos, current_zoom_level)

    -- Calculate target transform from the (possibly updated) viewport position
    local new_transform = calculate_zoom_transform(viewport_x, viewport_y, current_zoom_level)

    -- Get current position for interpolation
    local current_pos = obs.vec2()
    local current_scale = obs.vec2()

    local success = pcall(function()
        obs.obs_sceneitem_get_pos(sceneitem, current_pos)
        obs.obs_sceneitem_get_scale(sceneitem, current_scale)
    end)

    if not success then
        log("ERROR: Could not get current transform")
        return
    end

    -- Smooth interpolation
    local new_pos_x = lerp(current_pos.x, new_transform.pos_x, follow_speed)
    local new_pos_y = lerp(current_pos.y, new_transform.pos_y, follow_speed)

    -- Only update if we've moved significantly
    if math.abs(new_pos_x - current_pos.x) > 0.5 or math.abs(new_pos_y - current_pos.y) > 0.5 then
        local vec2 = obs.vec2()

        -- Update position
        vec2.x = new_pos_x
        vec2.y = new_pos_y
        pcall(function()
            obs.obs_sceneitem_set_pos(sceneitem, vec2)
        end)

        -- Keep scale at current zoom level
        vec2.x = current_zoom_level
        vec2.y = current_zoom_level
        pcall(function()
            obs.obs_sceneitem_set_scale(sceneitem, vec2)
        end)
    end
end

function on_timer()
    local success, err = pcall(update_follow)
    if not success then
        log("ERROR in timer callback: " .. tostring(err))
        stop_timer_safe()
    end
end

function start_timer()
    if not timer_active then
        timer_active = true
        local interval = 33  -- ~30 FPS
        obs.timer_add(on_timer, interval)
        log("Timer started")
    end
end

function stop_timer_safe()
    if timer_active then
        timer_active = false
        local success, err = pcall(function()
            obs.timer_remove(on_timer)
        end)
        if not success then
            log("Warning: Error stopping timer: " .. tostring(err))
        else
            log("Timer stopped safely")
        end
    end
end

-- Scene change handler
function on_scene_change(event)
    if event == obs.OBS_FRONTEND_EVENT_SCENE_CHANGED then
        log("Scene changed, updating source...")
        update_source()
    end
end

-- Hotkey callbacks
function on_toggle_zoom_in_hotkey(pressed)
    if pressed then
        log("Zoom IN hotkey pressed")
        zoom_in()
    end
end

function on_toggle_zoom_in_more_hotkey(pressed)
    if pressed then
        log("Zoom IN MORE hotkey pressed")
        zoom_in_more()
    end
end

function on_toggle_zoom_out_more_hotkey(pressed)
    if pressed then
        log("Zoom OUT MORE hotkey pressed")
        zoom_out_more()
    end
end

function on_toggle_zoom_out_hotkey(pressed)
    if pressed then
        log("Zoom OUT hotkey pressed")
        zoom_out()
    end
end

function on_toggle_follow_hotkey(pressed)
    if pressed then
        log("Follow hotkey pressed")
        toggle_follow()
    end
end

-- OBS script interface
function script_description()
    return [[Zoom to Mouse v3.4
Complete magnification zoom for OBS with full incremental zoom control.

Features:
- True magnification (scales source up)
- Mouse following with smooth interpolation
- Full incremental zoom control (+/- 0.5x)
- Toggle zoom in/out
- Follows mouse anywhere

Hotkeys (set in Settings > Hotkeys):
1. Zoom Toggle In - Zooms in at mouse position (uses slider value)
2. Zoom Toggle In More - Increases zoom by +0.5x (up to 5x max)
3. Zoom Toggle Out More - Decreases zoom by -0.5x (down to 1.1x min)
4. Zoom Toggle Out - Fully zooms out to original size
5. Follow Toggle - Toggles mouse following]]
end

function script_properties()
    local props = obs.obs_properties_create()
    
    -- Source selection
    local sources = obs.obs_properties_add_list(props, "source", "Zoom Source",
        obs.OBS_COMBO_TYPE_EDITABLE, obs.OBS_COMBO_FORMAT_STRING)
    
    -- Populate the list
    local all_sources = obs.obs_enum_sources()
    if all_sources then
        obs.obs_property_list_add_string(sources, "<None>", "")
        
        for _, src in ipairs(all_sources) do
            local name = obs.obs_source_get_name(src)
            local type_id = obs.obs_source_get_id(src)
            
            if type_id == "screen_capture" or type_id == "monitor_capture" or 
               type_id == "display_capture" or type_id == "xshm_input" then
                obs.obs_property_list_add_string(sources, name, name)
            end
        end
        
        obs.source_list_release(all_sources)
    end
    
    -- Zoom settings
    obs.obs_properties_add_float_slider(props, "zoom_value", "Zoom Level", 1.1, 5.0, 0.1)
    obs.obs_properties_add_float_slider(props, "follow_speed", "Follow Speed", 0.01, 1.0, 0.01)
    obs.obs_properties_add_float_slider(props, "pan_margin", "Pan Margin (lazy zone %)", 0.0, 0.45, 0.01)
    obs.obs_properties_add_bool(props, "auto_follow", "Auto Follow When Zoomed")
    obs.obs_properties_add_bool(props, "follow_outside_bounds", "Follow Outside Source Bounds")
    obs.obs_properties_add_bool(props, "debug_mode", "Debug Mode")
    
    -- Action buttons
    obs.obs_properties_add_button(props, "refresh", "Refresh Sources",
        function()
            log("Refresh button clicked")
            update_source()
            return true
        end)
    
    obs.obs_properties_add_button(props, "test_zoom_in", "Test Zoom In",
        function()
            log("=== TEST ZOOM IN ===")
            zoom_in()
            return true
        end)
    
    obs.obs_properties_add_button(props, "test_zoom_in_more", "Test Zoom In More",
        function()
            log("=== TEST ZOOM IN MORE ===")
            zoom_in_more()
            return true
        end)
    
    obs.obs_properties_add_button(props, "test_zoom_out_more", "Test Zoom Out More",
        function()
            log("=== TEST ZOOM OUT MORE ===")
            zoom_out_more()
            return true
        end)
    
    obs.obs_properties_add_button(props, "test_zoom_out", "Test Zoom Out",
        function()
            log("=== TEST ZOOM OUT ===")
            zoom_out()
            return true
        end)
    
    obs.obs_properties_add_button(props, "toggle_follow_btn", "Toggle Follow",
        function()
            log("=== TOGGLE FOLLOW ===")
            toggle_follow()
            return true
        end)
    
    obs.obs_properties_add_button(props, "check_info", "Check Source Info",
        function()
            log("=== SOURCE INFO CHECK ===")
            if source then
                local source_type = obs.obs_source_get_id(source)
                
                log(string.format("Source: %s (%s, %dx%d)", 
                    source_name, source_type, source_size.width, source_size.height))
                log("Sceneitem: " .. (sceneitem and "FOUND" or "NOT FOUND"))
                log("Zoom state: " .. (is_zoomed and "ZOOMED" or "NOT ZOOMED"))
                log("Current zoom level: " .. string.format("%.1fx", current_zoom_level))
                log("Follow state: " .. (is_following and "FOLLOWING" or "NOT FOLLOWING"))
                
                if sceneitem then
                    local pos = obs.vec2()
                    local scale = obs.vec2()
                    local success = pcall(function()
                        obs.obs_sceneitem_get_pos(sceneitem, pos)
                        obs.obs_sceneitem_get_scale(sceneitem, scale)
                    end)
                    
                    if success then
                        log(string.format("Current position: (%.1f, %.1f)", pos.x, pos.y))
                        log(string.format("Current scale: (%.3f, %.3f)", scale.x, scale.y))
                    end
                end
            else
                log("No source available")
            end
            return true
        end)
    
    return props
end

function script_update(settings)
    local old_source = source_name
    
    source_name = obs.obs_data_get_string(settings, "source") or ""
    zoom_value = obs.obs_data_get_double(settings, "zoom_value") or 2.0
    follow_speed = obs.obs_data_get_double(settings, "follow_speed") or 0.25
    pan_margin = obs.obs_data_get_double(settings, "pan_margin") or 0.15
    auto_follow = obs.obs_data_get_bool(settings, "auto_follow") or true
    follow_outside_bounds = obs.obs_data_get_bool(settings, "follow_outside_bounds") or true
    debug_mode = obs.obs_data_get_bool(settings, "debug_mode") or true

    log(string.format("Settings updated - Source: '%s', Zoom: %.1f, Pan margin: %.2f", source_name, zoom_value, pan_margin))
    
    if source_name ~= old_source then
        update_source()
    end
end

function script_defaults(settings)
    obs.obs_data_set_default_double(settings, "zoom_value", 2.0)
    obs.obs_data_set_default_double(settings, "follow_speed", 0.25)
    obs.obs_data_set_default_double(settings, "pan_margin", 0.15)
    obs.obs_data_set_default_bool(settings, "auto_follow", true)
    obs.obs_data_set_default_bool(settings, "follow_outside_bounds", true)
    obs.obs_data_set_default_bool(settings, "debug_mode", true)
end

function script_load(settings)
    log("=== SCRIPT LOADING v" .. VERSION .. " ===")
    
    -- Load settings
    source_name = obs.obs_data_get_string(settings, "source") or ""
    zoom_value = obs.obs_data_get_double(settings, "zoom_value") or 2.0
    follow_speed = obs.obs_data_get_double(settings, "follow_speed") or 0.25
    pan_margin = obs.obs_data_get_double(settings, "pan_margin") or 0.15
    auto_follow = obs.obs_data_get_bool(settings, "auto_follow") or true
    follow_outside_bounds = obs.obs_data_get_bool(settings, "follow_outside_bounds") or true
    debug_mode = obs.obs_data_get_bool(settings, "debug_mode") or true
    
    -- Register hotkeys
    log("Registering hotkeys...")
    hotkey_zoom_in = obs.obs_hotkey_register_frontend("zoom_toggle_in", "Zoom Toggle In", on_toggle_zoom_in_hotkey)
    hotkey_zoom_in_more = obs.obs_hotkey_register_frontend("zoom_toggle_in_more", "Zoom Toggle In More", on_toggle_zoom_in_more_hotkey)
    hotkey_zoom_out_more = obs.obs_hotkey_register_frontend("zoom_toggle_out_more", "Zoom Toggle Out More", on_toggle_zoom_out_more_hotkey)
    hotkey_zoom_out = obs.obs_hotkey_register_frontend("zoom_toggle_out", "Zoom Toggle Out", on_toggle_zoom_out_hotkey)
    hotkey_follow = obs.obs_hotkey_register_frontend("follow_toggle", "Follow Toggle", on_toggle_follow_hotkey)
    
    -- Load saved hotkey data
    local hotkey_save = obs.obs_data_get_array(settings, "hotkey_zoom_in")
    if hotkey_save then
        obs.obs_hotkey_load(hotkey_zoom_in, hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
    
    hotkey_save = obs.obs_data_get_array(settings, "hotkey_zoom_in_more")
    if hotkey_save then
        obs.obs_hotkey_load(hotkey_zoom_in_more, hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
    
    hotkey_save = obs.obs_data_get_array(settings, "hotkey_zoom_out_more")
    if hotkey_save then
        obs.obs_hotkey_load(hotkey_zoom_out_more, hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
    
    hotkey_save = obs.obs_data_get_array(settings, "hotkey_zoom_out")
    if hotkey_save then
        obs.obs_hotkey_load(hotkey_zoom_out, hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
    
    hotkey_save = obs.obs_data_get_array(settings, "hotkey_follow")
    if hotkey_save then
        obs.obs_hotkey_load(hotkey_follow, hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
    
    -- Register scene change callback
    obs.obs_frontend_add_event_callback(on_scene_change)
    
    -- Initial source setup
    update_source()
    
    log("Script loaded")
    log("IMPORTANT: Set up these hotkeys in Settings > Hotkeys:")
    log("1. 'Zoom Toggle In' - Initial zoom (uses slider value)")
    log("2. 'Zoom Toggle In More' - Increase zoom by +0.5x")
    log("3. 'Zoom Toggle Out More' - Decrease zoom by -0.5x")
    log("4. 'Zoom Toggle Out' - Full zoom out to original")
    log("5. 'Follow Toggle' - Toggle mouse following")
end

function script_save(settings)
    if hotkey_zoom_in then
        local hotkey_save = obs.obs_hotkey_save(hotkey_zoom_in)
        obs.obs_data_set_array(settings, "hotkey_zoom_in", hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
    
    if hotkey_zoom_in_more then
        local hotkey_save = obs.obs_hotkey_save(hotkey_zoom_in_more)
        obs.obs_data_set_array(settings, "hotkey_zoom_in_more", hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
    
    if hotkey_zoom_out_more then
        local hotkey_save = obs.obs_hotkey_save(hotkey_zoom_out_more)
        obs.obs_data_set_array(settings, "hotkey_zoom_out_more", hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
    
    if hotkey_zoom_out then
        local hotkey_save = obs.obs_hotkey_save(hotkey_zoom_out)
        obs.obs_data_set_array(settings, "hotkey_zoom_out", hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
    
    if hotkey_follow then
        local hotkey_save = obs.obs_hotkey_save(hotkey_follow)
        obs.obs_data_set_array(settings, "hotkey_follow", hotkey_save)
        obs.obs_data_array_release(hotkey_save)
    end
end

function script_unload()
    log("Script unloading...")
    
    if sceneitem then
        obs.obs_sceneitem_release(sceneitem)
    end
    
    if source then
        obs.obs_source_release(source)
    end
    
    stop_timer_safe()
    obs.obs_frontend_remove_event_callback(on_scene_change)
    
    log("Script unloaded")
end