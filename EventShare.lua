require "lib/lib_InterfaceOptions";

local FRAME = Component.GetFrame("Main");
local CIRCLE = Component.GetWidget("Circle");
local PERCENT = Component.GetWidget("Percent");
local DETAIL = Component.GetWidget("Detail");
local BADGE = Component.GetWidget("Badge");

local options = {showFull = true, labelLeft = false, fadeFull = false,
	minutes = 60, limit = 6, reduced = 25, titles = ""};
local records = {};
local coverageStart;
local owner;
local hudVisible = true;
local displayState = "starting";
local lastWall;
local lastClient;
local lastSaved;
local MAX_HISTORY = 300 * 60;
local fadeSince;
local fading = false;
local lastState;
local lastCount;
local clearHistoryChecked;

local function ApplyVisibility(count)
	local changed = lastState ~= displayState or lastCount ~= count or not fadeSince;
	lastState = displayState;
	lastCount = count;
	if changed then
		fadeSince = System.GetClientTime();
		fading = false;
		FRAME:ParamTo("alpha", 1, 0);
	end
	if displayState ~= "full" or not options.fadeFull then
		fading = false;
		FRAME:ParamTo("alpha", 1, 0);
	elseif not fading and System.GetElapsedTime(fadeSince) >= 5 then
		fading = true;
		FRAME:ParamTo("alpha", 0, 0.4);
	end
	FRAME:Show(displayState ~= "full" or options.showFull);
end

-- A local calendar timestamp works across UI reloads without relying on os.time.
local function WallTime()
	local d = System.GetDate("*t");
	if type(d) ~= "table" or not d.year or not d.month or not d.day
		or not d.hour or not d.min or not d.sec then
		return nil;
	end
	local year = d.year;
	local month = d.month;
	if month <= 2 then
		year = year - 1;
		month = month + 12;
	end
	local days = 365 * year + math.floor(year / 4) - math.floor(year / 100)
		+ math.floor(year / 400) + math.floor((153 * (month - 3) + 2) / 5) + d.day - 1;
	return ((days * 24 + d.hour) * 60 + d.min) * 60 + d.sec;
end

local function Save(now)
	if owner and now then
		Component.SaveSetting("history:" .. owner, {
			records = records, coverage = coverageStart, lastSeen = now,
		});
		lastSaved = now;
	end
end

local function IsDeployedThumper(title)
	local lower = string.lower(title);
	return lower:find("thumper", 1, true) ~= nil
		and lower:find("crashed thumper", 1, true) == nil;
end

local function Matches(title)
	if IsDeployedThumper(title) then
		return false;
	end
	if options.titles:match("^%s*$") then
		return true;
	end
	local lower = string.lower(title);
	for entry in string.gmatch(options.titles, "[^,]+") do
		entry = entry:match("^%s*(.-)%s*$");
		if entry ~= "" and lower:find(string.lower(entry), 1, true) then
			return true;
		end
	end
	return false;
end

local function IsDailyReward(args)
	if args.title ~= "Mission Complete" or type(args.stats) ~= "table"
		or next(args.stats) ~= nil or type(args.rewards) ~= "table" then
		return false;
	end
	for _, reward in ipairs(args.rewards) do
		if type(reward) == "table" and reward.itemTypeId == 34106 then
			return true;
		end
	end
	return false;
end

local function Prune(now)
	local retained = {};
	for _, entry in ipairs(records) do
		if entry.time > now - MAX_HISTORY and entry.time <= now then
			retained[#retained + 1] = entry;
		end
	end
	records = retained;
end

local function RebuildCounts()
	local accepted = {};
	local first = 1;
	for _, entry in ipairs(records) do
		while first <= #accepted and accepted[first] <= entry.time - options.minutes * 60 do
			first = first + 1;
		end
		entry.counted = Matches(entry.title) and #accepted - first + 1 < options.limit;
		if entry.counted then
			accepted[#accepted + 1] = entry.time;
		end
	end
end

local function Clock()
	local now = WallTime();
	if not now then
		return nil;
	end
	local client = System.GetClientTime();
	if lastWall and lastClient then
		local elapsed = System.GetElapsedTime(lastClient);
		if math.abs((now - lastWall) - elapsed) > 5 then
			log("[eventshare] local clock changed; history reset and coverage restarted");
			records = {};
			coverageStart = now;
			Save(now);
		end
	end
	lastWall = now;
	lastClient = client;
	return now;
end

local function Render(now)
	if not hudVisible then
		displayState = "HUD hidden";
		FRAME:Show(false);
		return;
	end
	if not owner or not now or not coverageStart then
		displayState = "waiting for player or clock";
		ApplyVisibility(0);
		CIRCLE:SetParam("tint", "#E1B342");
		PERCENT:SetTextColor("#E1B342");
		PERCENT:SetText("?");
		DETAIL:SetText("Waiting for player and clock");
		return;
	end
	Prune(now);
	local active = {};
	for _, entry in ipairs(records) do
		if entry.counted and entry.time > now - options.minutes * 60 then
			active[#active + 1] = entry.time;
		end
	end
	table.sort(active);
	local complete = now - coverageStart >= options.minutes * 60;
	local count = #active;
	local color;
	if count >= options.limit then
		displayState = "reduced";
		color = "#F05C5C";
		local wait = math.max(0, math.ceil(active[1] + options.minutes * 60 - now));
		PERCENT:SetText(tostring(options.reduced) .. "%");
		DETAIL:SetText(string.format("Full share in\n%s%02d:%02d",
			complete and "" or "at least ", math.floor(wait / 60), wait % 60));
	elseif not complete then
		displayState = "incomplete history";
		color = "#E1B342";
		PERCENT:SetText("?");
		DETAIL:SetText(string.format("No event history...\nComplete %d/%d", count, options.limit));
	else
		displayState = "full";
		color = "#35C96B";
		PERCENT:SetText("100%");
		DETAIL:SetText(string.format("Full share for\nnext %d event(s)", options.limit - count));
	end
	CIRCLE:SetParam("tint", color);
	PERCENT:SetTextColor(color);
	ApplyVisibility(count);
end

local function LogHud()
	local bounds = FRAME:GetBounds(false);
	log("[eventshare] HUD: state=" .. displayState .. ", requested=" .. tostring(hudVisible)
		.. ", visible=" .. tostring(FRAME:IsVisible()) .. ", left=" .. tostring(bounds.left)
		.. ", top=" .. tostring(bounds.top) .. ", width=" .. tostring(bounds.width)
		.. ", height=" .. tostring(bounds.height));
end

local function Tick()
	local now = Clock();
	if owner and now and not coverageStart then
		coverageStart = now;
		Save(now);
	end
	Render(now);
	if now and owner and (not lastSaved or now - lastSaved >= 5) then
		Save(now);
	end
	callback(Tick, nil, 1);
end

local function OnOptionChanged(id, value)
	local rebuild = false;
	if id == "EVENTSHARE_CLEAR_HISTORY" then
		local checked = value == true or value == "true";
		local clear = clearHistoryChecked == false and checked;
		clearHistoryChecked = checked;
		if clear then
			local now = Clock();
			if not owner or not now then
				log("[eventshare] cannot clear history until player and clock are ready; untick and retry");
				return;
			end
			records = {};
			coverageStart = now;
			fadeSince = nil;
			Save(now);
			log("[eventshare] event history cleared by user");
			Render(now);
			LogHud();
		end
		return;
	elseif id == "EVENTSHARE_SHOW_FULL" then
		options.showFull = value == true or value == "true";
		fadeSince = nil;
	elseif id == "EVENTSHARE_LABEL_LEFT" then
		options.labelLeft = value == true or value == "true";
		BADGE:SetDims(options.labelLeft
			and "right:100%; top:0; width:60; height:60"
			or "left:0; top:0; width:60; height:60");
		DETAIL:SetDims(options.labelLeft
			and "left:0; right:100%-68; top:4; height:56"
			or "left:68; right:100%; top:4; height:56");
		DETAIL:SetAlignment("halign", options.labelLeft and "right" or "left");
	elseif id == "EVENTSHARE_FADE_FULL" then
		options.fadeFull = value == true or value == "true";
		fadeSince = nil;
	elseif id == "EVENTSHARE_WINDOW" then
		local minutes = tonumber(value) or options.minutes;
		rebuild = minutes ~= options.minutes;
		options.minutes = minutes;
	elseif id == "EVENTSHARE_LIMIT" then
		local limit = tonumber(value) or options.limit;
		rebuild = limit ~= options.limit;
		options.limit = limit;
	elseif id == "EVENTSHARE_REDUCED" then
		options.reduced = tonumber(value) or options.reduced;
	elseif id == "EVENTSHARE_TITLES" then
		local titles = value or "";
		rebuild = titles ~= options.titles;
		options.titles = titles;
	end
	local now = Clock();
	if rebuild and owner and now then
		RebuildCounts();
		Save(now);
	end
	Render(now);
end

function OnComponentLoad()
	InterfaceOptions.AddCheckBox({id = "EVENTSHARE_SHOW_FULL", label = "Show when full share is available", default = true});
	InterfaceOptions.AddCheckBox({id = "EVENTSHARE_LABEL_LEFT", label = "Text on the left (right aligned)", default = false});
	InterfaceOptions.AddCheckBox({id = "EVENTSHARE_FADE_FULL", label = "Fade after 5 seconds when a full share is available", default = false});
	InterfaceOptions.AddSlider({id = "EVENTSHARE_WINDOW", label = "Rolling window (minutes)", default = 60,
		min = 10, max = 300, inc = 10, format = "%0.0f", subtab = {"Debug"}});
	InterfaceOptions.AddSlider({id = "EVENTSHARE_LIMIT", label = "Events before reduced share", default = 6,
		min = 1, max = 20, inc = 1, format = "%0.0f", subtab = {"Debug"}});
	InterfaceOptions.AddSlider({id = "EVENTSHARE_REDUCED", label = "Reduced share", default = 25,
		min = 0, max = 100, inc = 1, format = "%0.0f", suffix = "%", subtab = {"Debug"}});
	InterfaceOptions.AddTextInput({id = "EVENTSHARE_TITLES", label = "Count reward titles containing (comma-separated; blank = all)",
		default = "", maxlen = 256, subtab = {"Debug"}});
	InterfaceOptions.AddCheckBox({id = "EVENTSHARE_CLEAR_HISTORY", label = "Clear event history (untick to rearm)",
		tooltip = "Tick to clear this character's saved events and restart at yellow ?. This does not reset the server's reward limit.",
		default = false, subtab = {"Debug"}});
	InterfaceOptions.AddMovableFrame({frame = FRAME, label = "Event Share", scalable = true});
	InterfaceOptions.SetCallbackFunc(OnOptionChanged, "Event Share");
	Tick();
	callback(LogHud, nil, 3);
end

function OnPlayerReady()
	local name, _, _, _, id = Player.GetInfo();
	if not id and type(name) == "table" then
		id = name.id or name.characterId or name.name;
	elseif not id then
		id = name;
	end
	if not id then
		log("[eventshare] cannot identify player; tracking unavailable");
		return;
	end
	local key = tostring(id);
	if owner == key then
		return;
	end
	owner = key;
	local now = Clock();
	records = {};
	coverageStart = now;
	local saved = Component.GetSetting("history:" .. owner);
	local needsRebuild = false;
	if now and type(saved) == "table" and type(saved.records) == "table" then
		for _, entry in ipairs(saved.records) do
			if type(entry) == "table" and type(entry.time) == "number" and type(entry.title) == "string" then
				records[#records + 1] = entry;
				if type(entry.counted) ~= "boolean" or (entry.counted and IsDeployedThumper(entry.title)) then
					needsRebuild = true;
				end
			end
		end
		if type(saved.coverage) == "number" and saved.coverage <= now then
			coverageStart = saved.coverage;
		end
		-- Older versions restarted coverage after a gap despite retaining these events.
		for _, entry in ipairs(records) do
			if entry.time <= now then
				coverageStart = math.min(coverageStart, entry.time);
			end
		end
	end
	if now then
		if needsRebuild then
			RebuildCounts();
		end
		Prune(now);
		Save(now);
	end
	Render(now);
	LogHud();
end

function OnEncounterReward(args)
	log("[eventshare] reward payload: " .. tostring(args));
	local now = Clock();
	if not owner or not now or not coverageStart then
		log("[eventshare] reward received before player or clock ready; not counted");
		if owner and not now then
			coverageStart = nil;
			Save(lastWall);
		end
		return;
	end
	if type(args) ~= "table" or type(args.title) ~= "string" or args.title == "" then
		log("[eventshare] reward has no title; not counted");
		coverageStart = now;
		Save(now);
		Render(now);
		return;
	end
	if IsDailyReward(args) then
		log("[eventshare] reward: " .. args.title .. " (daily reward suppressed)");
		return;
	end
	Prune(now);
	local active = 0;
	for _, entry in ipairs(records) do
		if entry.counted and entry.time > now - options.minutes * 60 then
			active = active + 1;
		end
	end
	local matches = Matches(args.title);
	local counted = matches and active < options.limit;
	if counted then
		fadeSince = nil;
	end
	records[#records + 1] = {time = now, title = args.title, counted = counted};
	Save(now);
	local reason = counted and "counted" or (matches and "limit reached"
		or (IsDeployedThumper(args.title) and "deployed thumper" or "filtered"));
	log("[eventshare] reward: " .. args.title .. " (" .. reason .. ")");
	log("[eventshare] tracking: active before=" .. active .. ", limit=" .. options.limit
		.. ", window minutes=" .. options.minutes .. ", completion time=" .. tostring(now));
	Render(now);
	LogHud();
end

function OnMissionStatusUpdate(args)
	if type(args) == "table" and (args.status == "completed" or args.daily) then
		log("[eventshare] mission status: " .. tostring(args));
	end
end

function OnAchievementCompleted(args)
	if type(args) == "table" and args.isDaily then
		log("[eventshare] daily achievement completed: " .. tostring(args));
	end
end

function OnAchievementProgressNotice(args)
	if type(args) == "table" and args.daily then
		log("[eventshare] daily achievement progress: " .. tostring(args));
	end
end

function OnHudShow(args)
	if args then
		local show = args.show == true;
		if not show and args.reticle_scope then
			show = (tonumber(args.requests) or 1) <= 1;
		end
		local changed = hudVisible ~= show;
		hudVisible = show;
		if changed and show then
			fadeSince = nil;
		end
		Render(Clock());
		if changed then
			LogHud();
		end
	end
end
