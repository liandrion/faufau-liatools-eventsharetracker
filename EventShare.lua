require "lib/lib_InterfaceOptions";

local FRAME = Component.GetFrame("Main");
local CIRCLE = Component.GetWidget("Circle");
local PERCENT = Component.GetWidget("Percent");
local DETAIL = Component.GetWidget("Detail");

local options = {showFull = true, minutes = 60, limit = 6, reduced = 25, titles = ""};
local records = {};
local coverageStart;
local owner;
local hudVisible = true;
local displayState = "starting";
local lastWall;
local lastClient;
local lastSaved;
local MAX_HISTORY = 300 * 60;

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
		FRAME:Show(true);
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
		DETAIL:SetText(string.format("Estimated full share in\n%s%02d:%02d",
			complete and "" or "at least ", math.floor(wait / 60), wait % 60));
	elseif not complete then
		displayState = "incomplete history";
		color = "#E1B342";
		local wait = math.max(0, math.ceil(coverageStart + options.minutes * 60 - now));
		PERCENT:SetText("?");
		DETAIL:SetText(string.format("Estimate unavailable\nHistory ready in %02d:%02d",
			math.floor(wait / 60), wait % 60));
	else
		displayState = "full";
		color = "#35C96B";
		PERCENT:SetText("100%");
		DETAIL:SetText(string.format("Estimated full share for\nnext %d event(s)", options.limit - count));
	end
	CIRCLE:SetParam("tint", color);
	PERCENT:SetTextColor(color);
	FRAME:Show(count >= options.limit or not complete or options.showFull);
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
	if id == "EVENTSHARE_SHOW_FULL" then
		options.showFull = value == true or value == "true";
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
	InterfaceOptions.AddSlider({id = "EVENTSHARE_WINDOW", label = "Rolling window (minutes)", default = 60,
		min = 10, max = 300, inc = 10, format = "%0.0f", subtab = {"Debug"}});
	InterfaceOptions.AddSlider({id = "EVENTSHARE_LIMIT", label = "Events before reduced share", default = 6,
		min = 1, max = 20, inc = 1, format = "%0.0f", subtab = {"Debug"}});
	InterfaceOptions.AddSlider({id = "EVENTSHARE_REDUCED", label = "Reduced share", default = 25,
		min = 0, max = 100, inc = 1, format = "%0.0f", suffix = "%", subtab = {"Debug"}});
	InterfaceOptions.AddTextInput({id = "EVENTSHARE_TITLES", label = "Count reward titles containing (comma-separated; blank = all)",
		default = "", maxlen = 256, subtab = {"Debug"}});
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
		if type(saved.coverage) == "number" and type(saved.lastSeen) == "number"
			and now >= saved.lastSeen and now - saved.lastSeen <= 7
			and saved.coverage <= now then
			coverageStart = saved.coverage;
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
	Prune(now);
	local active = 0;
	for _, entry in ipairs(records) do
		if entry.counted and entry.time > now - options.minutes * 60 then
			active = active + 1;
		end
	end
	local matches = Matches(args.title);
	local counted = matches and active < options.limit;
	records[#records + 1] = {time = now, title = args.title, counted = counted};
	Save(now);
	local reason = counted and "counted" or (matches and "limit reached"
		or (IsDeployedThumper(args.title) and "deployed thumper" or "filtered"));
	log("[eventshare] reward: " .. args.title .. " (" .. reason .. ")");
	Render(now);
	LogHud();
end

function OnHudShow(args)
	if args then
		local show = args.show == true;
		if not show and args.reticle_scope then
			show = (tonumber(args.requests) or 1) <= 1;
		end
		local changed = hudVisible ~= show;
		hudVisible = show;
		Render(Clock());
		if changed then
			LogHud();
		end
	end
end
