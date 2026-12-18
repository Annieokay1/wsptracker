addon.name      = 'wsptracker';
addon.author    = 'Custom';
addon.version   = '1.9';
addon.desc      = 'Auto-detecting multi-weapon Weapon Skill Point (WSP) tracker with EXP & /check verification.';

require('common');
local imgui    = require('imgui');
local settings = require('settings');

local default_settings = T{
    active     = 'Destroyers',
    visible    = true,
    paused     = false,
    auto_equip = true,
    chat_log   = true,
    exp_check  = true,
    min_exp    = 1,
    weapons    = T{
        ['Destroyers'] = T{ points = 0, goal = 500 },
    },
};

local config = settings.load(default_settings);
local is_open = { config.visible };
local new_goal_input = { 500 };

-- Runtime per-monster verification state (keyed by enemy Server ID)
-- checked_mobs[mob_id]  = true (EP or higher) | false (Too Weak)
-- pending_wsp[mob_id]   = { { weapon = string, points = number, reason = string }, ... }
local checked_mobs = {};
local pending_wsp  = {};

local function ensure_defaults()
    if (config.paused == nil) then
        config.paused = false;
    end
    if (config.auto_equip == nil) then
        config.auto_equip = true;
    end
    if (config.chat_log == nil) then
        config.chat_log = true;
    end
    if (config.exp_check == nil) then
        config.exp_check = true;
    end
    if (config.min_exp == nil or config.min_exp < 1) then
        config.min_exp = 1;
    end
    if (config.weapons == nil) then
        config.weapons = T{};
    end
    if (config.active == nil or config.active == '') then
        config.active = 'Destroyers';
    end
    if (config.weapons[config.active] == nil) then
        config.weapons[config.active] = T{ points = 0, goal = 500 };
    end
    is_open[1] = (config.visible ~= false);
end

ensure_defaults();

settings.register('settings', 'settings_update', function(s)
    if (s ~= nil) then
        config = s;
    end
    ensure_defaults();
end);

-- Action Message IDs indicating a completely missed, evaded, parried, or shadow-absorbed WS
local miss_messages = {
    [14]  = true, -- Parried
    [15]  = true, -- Misses
    [30]  = true, -- Anticipates
    [31]  = true, -- Absorbed by shadows
    [32]  = true, -- Dodges
    [63]  = true, -- Misses (WS)
    [70]  = true, -- Parried
    [158] = true, -- Misses
    [188] = true, -- Uses WS, but misses target
    [242] = true, -- Misses
    [243] = true, -- Misses
    [282] = true, -- Evades
    [373] = true, -- Absorbed by shadows
};

-- /check Message IDs (0x029)
local valid_check_messages = {
    [171] = true, -- Easy Prey
    [172] = true, -- Decent Challenge
    [173] = true, -- Even Match
    [174] = true, -- Tough
    [175] = true, -- Very Tough
    [176] = true, -- Incredibly Tough
    [249] = true, -- Impossible to Gauge
};

-- Kill EXP / Limit Point Message IDs (0x02D)
local exp_gain_messages = {
    [8]   = true, -- Gains X experience points
    [253] = true, -- Gains X experience points (chain)
    [371] = true, -- Gains X limit points
    [372] = true, -- Gains X limit points (chain)
};

-- Skillchain Message ID -> { points = total WSP, name = Skillchain Name }
local sc_info = {
    -- Level 3 Skillchains (+4 bonus = 5 total)
    [288] = { points = 5, name = 'Light' },
    [289] = { points = 5, name = 'Darkness' },
    [385] = { points = 5, name = 'Double Light' },
    [386] = { points = 5, name = 'Double Darkness' },
    -- Level 2 Skillchains (+2 bonus = 3 total)
    [290] = { points = 3, name = 'Gravitation' },
    [291] = { points = 3, name = 'Fragmentation' },
    [292] = { points = 3, name = 'Distortion' },
    [293] = { points = 3, name = 'Fusion' },
    [387] = { points = 3, name = 'Gravitation' },
    [388] = { points = 3, name = 'Fragmentation' },
    [389] = { points = 3, name = 'Distortion' },
    [390] = { points = 3, name = 'Fusion' },
    -- Level 1 Skillchains (+1 bonus = 2 total)
    [294] = { points = 2, name = 'Compression' },
    [295] = { points = 2, name = 'Liquefaction' },
    [296] = { points = 2, name = 'Induration' },
    [297] = { points = 2, name = 'Reverberation' },
    [298] = { points = 2, name = 'Transfixion' },
    [299] = { points = 2, name = 'Scission' },
    [300] = { points = 2, name = 'Detonation' },
    [301] = { points = 2, name = 'Impaction' },
    [391] = { points = 2, name = 'Compression' },
    [392] = { points = 2, name = 'Liquefaction' },
    [393] = { points = 2, name = 'Induration' },
    [394] = { points = 2, name = 'Reverberation' },
    [395] = { points = 2, name = 'Transfixion' },
    [396] = { points = 2, name = 'Scission' },
    [397] = { points = 2, name = 'Detonation' },
    [398] = { points = 2, name = 'Impaction' },
};

local function save_config()
    config.visible = is_open[1];
    settings.save();
end

local function get_active()
    if (config.weapons[config.active] == nil) then
        config.weapons[config.active] = T{ points = 0, goal = 500 };
    end
    return config.weapons[config.active];
end

local function get_pending_total_for_active()
    local total = 0;
    for _, entries in pairs(pending_wsp) do
        for _, entry in ipairs(entries) do
            if (entry.weapon == config.active) then
                total = total + entry.points;
            end
        end
    end
    return total;
end

local function get_sorted_weapon_names()
    local names = {};
    for name, _ in pairs(config.weapons) do
        table.insert(names, name);
    end
    table.sort(names, function(a, b)
        return a:lower() < b:lower();
    end);
    return names;
end

-- Read an equipped item's exact name from Ashita memory (Slot 0 = Main, Slot 2 = Ranged)
local function get_equipped_slot_name(slot_id)
    local inv = AshitaCore:GetMemoryManager():GetInventory();
    local res = AshitaCore:GetResourceManager();
    if (inv == nil or res == nil) then
        return nil;
    end

    local eq = inv:GetEquippedItem(slot_id);
    if (eq == nil or eq.Index == 0) then
        return nil;
    end

    local container = bit.rshift(bit.band(eq.Index, 0xFF00), 8);
    local slot      = bit.band(eq.Index, 0x00FF);
    local item      = inv:GetContainerItem(container, slot);
    if (item == nil or item.Id == 0) then
        return nil;
    end

    local item_res = res:GetItemById(item.Id);
    if (item_res == nil or item_res.Name == nil) then
        return nil;
    end

    return item_res.Name[1];
end

-- Case-insensitive lookup for a saved weapon profile
local function find_matching_profile(equipped_name)
    if (equipped_name == nil or equipped_name == '') then
        return nil;
    end
    local target = equipped_name:lower();
    for name, _ in pairs(config.weapons) do
        if (name:lower() == target) then
            return name;
        end
    end
    return nil;
end

-- Sync active profile against Main Hand (slot 0) first, falling back to Ranged (slot 2)
local function sync_equipped_weapon()
    local main_name   = get_equipped_slot_name(0);
    local ranged_name = get_equipped_slot_name(2);
    local candidate   = (main_name ~= nil and main_name ~= '') and main_name or ranged_name;

    if (not config.auto_equip) then
        return candidate, config.active;
    end

    local matched = find_matching_profile(main_name);
    if (matched == nil) then
        matched = find_matching_profile(ranged_name);
    end

    if (matched ~= nil and matched ~= config.active) then
        config.active = matched;
        save_config();
    end

    return candidate, matched;
end

local function add_points_to_weapon(weapon_name, amount, reason)
    if (config.weapons[weapon_name] == nil) then
        config.weapons[weapon_name] = T{ points = 0, goal = 500 };
    end
    local w = config.weapons[weapon_name];
    local prev_points = w.points;
    w.points = math.max(0, w.points + amount);
    save_config();

    if (config.chat_log and reason ~= nil) then
        print(string.format('[WSPTracker] %+d WSP (%s) -> %s: %d / %d', amount, reason, weapon_name, w.points, w.goal));
    end

    if (prev_points < w.goal and w.points >= w.goal) then
        print(string.format('[WSPTracker] *** GOAL COMPLETE! %s reached %d / %d WSP! ***', weapon_name, w.points, w.goal));
    end
end

local function add_points(amount, reason)
    add_points_to_weapon(config.active, amount, reason);
end

local function flush_pending_mob(mob_id, verify_label)
    local entries = pending_wsp[mob_id];
    if (entries == nil) then
        return;
    end
    pending_wsp[mob_id] = nil;
    for _, entry in ipairs(entries) do
        local label = verify_label and string.format('%s - %s', entry.reason, verify_label) or entry.reason;
        add_points_to_weapon(entry.weapon, entry.points, label);
    end
end

local function discard_pending_mob(mob_id, reason_label)
    local entries = pending_wsp[mob_id];
    if (entries == nil) then
        return;
    end
    pending_wsp[mob_id] = nil;
    if (config.chat_log) then
        local total = 0;
        for _, entry in ipairs(entries) do
            total = total + entry.points;
        end
        print(string.format('[WSPTracker] Discarded %d pending WSP (%s).', total, reason_label));
    end
end

local function print_help()
    print('[WSPTracker] Commands:');
    print('  /wsp                      - Toggle HUD window');
    print('  /wsp pause                - Pause or resume automatic tracking');
    print('  /wsp auto                 - Toggle Main/Ranged weapon auto-detection');
    print('  /wsp expcheck             - Toggle EXP / Easy Prey+ verification');
    print('  /wsp minexp <num>         - Set minimum EXP required per kill (default: 1)');
    print('  /wsp commit               - Manually confirm all pending WSP');
    print('  /wsp log                  - Toggle chat notifications');
    print('  /wsp switch <name> [goal] - Switch to or create a weapon profile');
    print('  /wsp goal <num>           - Set point goal for active weapon');
    print('  /wsp set <num>            - Set current points for active weapon');
    print('  /wsp add <num>            - Add or subtract points for active weapon');
    print('  /wsp reset                - Reset active weapon points to 0');
    print('  /wsp delete <name>        - Delete an inactive weapon profile');
    print('  /wsp list                 - List all saved weapon profiles');
end

-- Parse incoming packets:
-- 0x028: Weapon Skill finish & skillchain detection
-- 0x029: /check result (Too Weak vs Easy Prey+)
-- 0x02D: Kill EXP / Limit Points gained
ashita.events.register('packet_in', 'wsptracker_packet_in', function(e)
    local party = AshitaCore:GetMemoryManager():GetParty();
    local player_id = party and party:GetMemberServerId(0) or 0;
    if (player_id == nil or player_id == 0) then
        return;
    end

    -- Handle /check results (0x029)
    if (e.id == 0x029) then
        local actor_id  = struct.unpack('I4', e.data, 0x04 + 1);
        local target_id = struct.unpack('I4', e.data, 0x08 + 1);
        local msg_id    = struct.unpack('H',  e.data, 0x18 + 1);

        if (actor_id == player_id and target_id ~= 0) then
            if (msg_id == 170) then
                -- Too Weak (0 EXP)
                checked_mobs[target_id] = false;
                discard_pending_mob(target_id, 'Too Weak');
            elseif (valid_check_messages[msg_id]) then
                -- Easy Prey or higher
                checked_mobs[target_id] = true;
                flush_pending_mob(target_id, 'EP+ Verified');
            end
        end
        return;
    end

    -- Handle Kill EXP / Limit Points (0x02D)
    if (e.id == 0x02D) then
        local recv_id   = struct.unpack('I4', e.data, 0x04 + 1);
        local target_id = struct.unpack('I4', e.data, 0x08 + 1);
        local exp_gain  = struct.unpack('I4', e.data, 0x10 + 1);
        local msg_id    = struct.unpack('H',  e.data, 0x18 + 1);

        if (recv_id == player_id and exp_gain_messages[msg_id]) then
            if (exp_gain >= config.min_exp) then
                if (target_id ~= 0 and pending_wsp[target_id] ~= nil) then
                    flush_pending_mob(target_id, string.format('%d EXP', exp_gain));
                else
                    -- Fallback if target_id wasn't populated on the EXP packet: flush oldest pending mob
                    for mob_id, _ in pairs(pending_wsp) do
                        flush_pending_mob(mob_id, string.format('%d EXP', exp_gain));
                        break;
                    end
                end
            else
                if (target_id ~= 0) then
                    discard_pending_mob(target_id, string.format('%d EXP < %d min', exp_gain, config.min_exp));
                end
            end
            if (target_id ~= 0) then
                checked_mobs[target_id] = nil;
            end
        end
        return;
    end

    -- Handle Weapon Skill action packet (0x028)
    if (config.paused or e.id ~= 0x028) then
        return;
    end

    local bit_data = e.data_raw;
    local bit_offset = 40; -- Skip 4-byte header + 1-byte size/sequence

    local function unpack_bits(len)
        local val = ashita.bits.unpack_be(bit_data, 0, bit_offset, len);
        bit_offset = bit_offset + len;
        return val;
    end

    local actor_id = unpack_bits(32);
    if (actor_id ~= player_id) then
        return;
    end

    local target_count = unpack_bits(10);
    local category     = unpack_bits(4);
    unpack_bits(16); -- param (WS ID)
    unpack_bits(16); -- unknown
    unpack_bits(32); -- recast

    -- Category 3 = Weapon Skill finish
    if (category ~= 3) then
        return;
    end

    if (config.auto_equip) then
        local _, matched = sync_equipped_weapon();
        if (matched == nil) then
            return;
        end
    end

    local primary_target = 0;
    local landed         = false;
    local earned         = 1; -- Base 1 point for landing a WS
    local sc_label       = 'Weapon Skill';

    for t_idx = 1, target_count do
        local tid = unpack_bits(32);
        if (t_idx == 1) then
            primary_target = tid;
        end
        local action_count = unpack_bits(4);

        for _ = 1, action_count do
            unpack_bits(5);  -- reaction
            unpack_bits(12); -- animation
            unpack_bits(7);  -- effect
            unpack_bits(3);  -- stagger
            unpack_bits(17); -- param (damage)
            local message = unpack_bits(10); -- action message ID
            unpack_bits(31); -- unknown

            if (not miss_messages[message]) then
                landed = true;
            end

            local has_added = unpack_bits(1);
            if (has_added == 1) then
                unpack_bits(6);  -- added effect animation
                unpack_bits(4);  -- added effect effect
                unpack_bits(17); -- added effect param (SC damage)
                local added_msg = unpack_bits(10); -- Skillchain message ID
                local info = sc_info[added_msg];
                if (info ~= nil) then
                    landed = true;
                    if (info.points > earned) then
                        earned = info.points;
                        sc_label = info.name;
                    end
                end
            end

            local has_spikes = unpack_bits(1);
            if (has_spikes == 1) then
                unpack_bits(6);
                unpack_bits(4);
                unpack_bits(14);
                unpack_bits(10);
            end
        end
    end

    if (not landed) then
        if (config.chat_log) then
            local current = get_active();
            print(string.format('[WSPTracker] Missed WS (0 WSP) -> %s: %d / %d', config.active, current.points, current.goal));
        end
        return;
    end

    -- Verify target grants EXP (Easy Prey or higher) if exp_check is enabled
    if (config.exp_check and primary_target ~= 0) then
        local status = checked_mobs[primary_target];
        if (status == false) then
            if (config.chat_log) then
                print('[WSPTracker] Target is Too Weak (0 WSP).');
            end
            return;
        elseif (status == true) then
            add_points(earned, sc_label);
            return;
        else
            -- Hold in pending queue until the target dies with EXP >= min_exp or is /checked as EP+
            if (pending_wsp[primary_target] == nil) then
                pending_wsp[primary_target] = {};
            end
            table.insert(pending_wsp[primary_target], {
                weapon = config.active,
                points = earned,
                reason = sc_label,
            });
            if (config.chat_log) then
                print(string.format('[WSPTracker] +%d WSP (%s) pending kill EXP for %s...', earned, sc_label, config.active));
            end
            return;
        end
    end

    add_points(earned, sc_label);
end);

-- Slash commands
ashita.events.register('command', 'wsptracker_command', function(e)
    local args = e.command:args();
    if (#args == 0 or args[1]:lower() ~= '/wsp') then
        return;
    end
    e.blocked = true;

    local sub = args[2] and args[2]:lower() or '';
    local current = get_active();

    if (#args == 1) then
        is_open[1] = not is_open[1];
        save_config();
    elseif (sub == 'help') then
        print_help();
    elseif (sub == 'pause') then
        config.paused = not config.paused;
        save_config();
        print(string.format('[WSPTracker] Tracking %s.', config.paused and 'PAUSED' or 'RESUMED'));
    elseif (sub == 'auto') then
        config.auto_equip = not config.auto_equip;
        save_config();
        print(string.format('[WSPTracker] Weapon auto-detect %s.', config.auto_equip and 'ENABLED' or 'DISABLED'));
    elseif (sub == 'expcheck') then
        config.exp_check = not config.exp_check;
        if (not config.exp_check) then
            for mob_id, _ in pairs(pending_wsp) do
                flush_pending_mob(mob_id, nil);
            end
        end
        save_config();
        print(string.format('[WSPTracker] EXP / Easy Prey+ verification %s.', config.exp_check and 'ENABLED' or 'DISABLED'));
    elseif (sub == 'minexp' and args[3] ~= nil) then
        config.min_exp = math.max(1, tonumber(args[3]) or 1);
        save_config();
        print(string.format('[WSPTracker] Minimum EXP per kill set to %d.', config.min_exp));
    elseif (sub == 'commit') then
        local count = 0;
        for mob_id, _ in pairs(pending_wsp) do
            flush_pending_mob(mob_id, 'Manual Commit');
            count = count + 1;
        end
        if (count == 0) then
            print('[WSPTracker] No pending WSP to commit.');
        end
    elseif (sub == 'log') then
        config.chat_log = not config.chat_log;
        save_config();
        print(string.format('[WSPTracker] Chat notifications %s.', config.chat_log and 'ENABLED' or 'DISABLED'));
    elseif (sub == 'switch' and args[3] ~= nil) then
        local name = args[3];
        local new_goal = tonumber(args[4]);
        if (config.weapons[name] == nil) then
            config.weapons[name] = T{ points = 0, goal = new_goal or 500 };
        elseif (new_goal ~= nil) then
            config.weapons[name].goal = new_goal;
        end
        config.active = name;
        save_config();
        local w = get_active();
        print(string.format('[WSPTracker] Active weapon: %s (%d / %d WSP)', config.active, w.points, w.goal));
    elseif (sub == 'goal' and args[3] ~= nil) then
        current.goal = math.max(1, tonumber(args[3]) or current.goal);
        save_config();
        print(string.format('[WSPTracker] %s goal set to %d WSP.', config.active, current.goal));
    elseif (sub == 'reset') then
        current.points = 0;
        pending_wsp = {};
        save_config();
        print(string.format('[WSPTracker] %s points reset to 0.', config.active));
    elseif (sub == 'set' and args[3] ~= nil) then
        current.points = math.max(0, tonumber(args[3]) or current.points);
        save_config();
        print(string.format('[WSPTracker] %s: %d / %d WSP', config.active, current.points, current.goal));
    elseif (sub == 'add' and args[3] ~= nil) then
        local delta = tonumber(args[3]) or 0;
        add_points(delta, 'Manual Adjustment');
    elseif (sub == 'delete' and args[3] ~= nil) then
        local target = args[3];
        if (target == config.active) then
            print('[WSPTracker] Switch to another weapon before deleting the active one.');
        elseif (config.weapons[target] ~= nil) then
            config.weapons[target] = nil;
            save_config();
            print(string.format('[WSPTracker] Deleted profile: %s', target));
        else
            print(string.format('[WSPTracker] Profile not found: %s', target));
        end
    elseif (sub == 'list') then
        print('[WSPTracker] Saved Weapons:');
        for _, name in ipairs(get_sorted_weapon_names()) do
            local data = config.weapons[name];
            local marker = (name == config.active) and ' (Active)' or '';
            print(string.format('  - %s: %d / %d WSP%s', name, data.points, data.goal, marker));
        end
    else
        print_help();
    end
end);

-- Render resizable ImGui window with automatic weapon sync & one-click registration
ashita.events.register('d3d_present', 'wsptracker_render', function()
    if (not is_open[1]) then
        return;
    end

    local equipped, matched = sync_equipped_weapon();
    local auto_paused = config.auto_equip and (matched == nil);

    imgui.SetNextWindowSize({ 285, 145 }, ImGuiCond_FirstUseEver);
    imgui.SetNextWindowSizeConstraints({ 240, 100 }, { 800, 600 });
    if (imgui.Begin('WSP Tracker', is_open, 0)) then
        -- Sorted weapon profile dropdown
        imgui.SetNextItemWidth(-1);
        if (imgui.BeginCombo('##weapon_select', config.active)) then
            for _, name in ipairs(get_sorted_weapon_names()) do
                local is_selected = (name == config.active);
                if (imgui.Selectable(name, is_selected)) then
                    config.active = name;
                    save_config();
                end
                if (is_selected) then
                    imgui.SetItemDefaultFocus();
                end
            end
            imgui.EndCombo();
        end

        local current = get_active();
        local pending_pts = get_pending_total_for_active();
        local is_complete = (current.points >= current.goal);
        local pct = math.min(current.points / current.goal, 1.0);
        local status = '';
        if (is_complete) then
            status = ' [COMPLETE!]';
        elseif (config.paused) then
            status = ' [PAUSED]';
        elseif (auto_paused) then
            status = ' [UNEQUIPPED]';
        end

        local pending_str = (pending_pts > 0) and string.format(' (+%d pending)', pending_pts) or '';
        imgui.Text(string.format('%s: %d / %d%s%s', config.active, current.points, current.goal, pending_str, status));

        if (is_complete) then
            imgui.PushStyleColor(ImGuiCol_PlotHistogram, { 0.20, 0.75, 0.30, 1.0 });
        end
        imgui.ProgressBar(pct, { -1, 18 }, string.format('%.1f%%', pct * 100));
        if (is_complete) then
            imgui.PopStyleColor();
        end

        if (imgui.SmallButton('-1')) then add_points(-1, nil); end
        imgui.SameLine();
        if (imgui.SmallButton('+1')) then add_points(1, nil); end
        imgui.SameLine();
        if (imgui.SmallButton('+2')) then add_points(2, nil); end
        imgui.SameLine();
        if (imgui.SmallButton('+3')) then add_points(3, nil); end
        imgui.SameLine();
        if (imgui.SmallButton('+5')) then add_points(5, nil); end
        imgui.SameLine();
        local pause_label = config.paused and 'Resume' or 'Pause';
        if (imgui.SmallButton(pause_label)) then
            config.paused = not config.paused;
            save_config();
        end

        -- One-click button to register an untracked Main Hand or Ranged weapon
        if (equipped ~= nil and equipped ~= '' and matched == nil) then
            imgui.Separator();
            imgui.SetNextItemWidth(75);
            imgui.InputInt('##new_goal', new_goal_input, 50, 100);
            if (new_goal_input[1] < 1) then
                new_goal_input[1] = 1;
            end
            imgui.SameLine();
            if (imgui.SmallButton(string.format('+ Track %s', equipped))) then
                config.weapons[equipped] = T{ points = 0, goal = new_goal_input[1] };
                config.active = equipped;
                save_config();
                print(string.format('[WSPTracker] Now tracking %s (Goal: %d WSP).', equipped, new_goal_input[1]));
            end
        end
    end
    imgui.End();
end);
