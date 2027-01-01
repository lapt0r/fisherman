-- Stranglethorn Fishing Extravaganza: a countdown to the left of the buff bar.
--
-- The name and times come from the in-game calendar. Its filters can leave the
-- event out, so Classic's schedule stands in: Sundays, 14:00 to 16:00 realm time.

local _, ns = ...

local HOLIDAY_ID = 301
local FALLBACK_NAME = "Stranglethorn Fishing Extravaganza"
local FALLBACK_HOUR, FALLBACK_LENGTH = 14, 2 * 3600

local TIMER_SIZE = 14
local BIG_AT, RED_AT = 5 * 60, 3 * 60 -- seconds left
local ORANGE = { 1, 0.5, 0 }
local RED = { 1, 0.15, 0.15 }
local GREEN = { 0.25, 1, 0.35 }
local WHITE = { 1, 1, 1 }

local DAY = 24 * 3600

local db, frame
local event -- { name, starts, ends, month, year, day, index }, the last three only from the calendar
local clockOffset = 0 -- from the game's second counter to realm time
local needsRead = true

-- Realm time as seconds since 1970, as if the realm were in UTC. Only ever
-- compared with other times made the same way.
local function ToSeconds(year, month, day, hour, minute)
	local y = month <= 2 and year - 1 or year
	local era = math.floor(y / 400)
	local yearOfEra = y - era * 400
	local dayOfYear = math.floor((153 * (month + (month > 2 and -3 or 9)) + 2) / 5) + day - 1
	local dayOfEra = yearOfEra * 365 + math.floor(yearOfEra / 4) - math.floor(yearOfEra / 100) + dayOfYear
	return (era * 146097 + dayOfEra - 719468) * DAY + hour * 3600 + minute * 60
end

local function FromCalendar(time)
	return ToSeconds(time.year, time.month, time.monthDay, time.hour, time.minute)
end

local function Now()
	return C_DateAndTime.GetServerTimeLocal() + clockOffset
end

-- The calendar counts months from whichever one it is showing.
local function MonthOffset(year, month)
	local shown = C_Calendar.GetMonthInfo(0)
	return (year - shown.year) * 12 + month - shown.month
end

local function FindInCalendar(today, now)
	local year, month, day = today.year, today.month, today.monthDay
	for _ = 0, 7 do
		local offset = MonthOffset(year, month)
		for index = 1, C_Calendar.GetNumDayEvents(offset, day) do
			local info = C_Calendar.GetDayEvent(offset, day, index)
			if info and not issecretvalue(info) and not issecretvalue(info.eventID) then
				if tonumber(info.eventID) == HOLIDAY_ID and FromCalendar(info.endTime) > now then
					return {
						name = info.title,
						starts = FromCalendar(info.startTime),
						ends = FromCalendar(info.endTime),
						year = year,
						month = month,
						day = day,
						index = index,
					}
				end
			end
		end
		day = day + 1
		if day > C_Calendar.GetMonthInfo(offset).numDays then
			day, month = 1, month + 1
			if month > 12 then
				month, year = 1, year + 1
			end
		end
	end
end

local function FromSchedule(now)
	local midnight = now - now % DAY
	local weekday = (now / DAY - now % DAY / DAY + 4) % 7 -- 0 is Sunday, as 1970 began on a Thursday
	local starts = midnight + (7 - weekday) % 7 * DAY + FALLBACK_HOUR * 3600
	if starts + FALLBACK_LENGTH <= now then
		starts = starts + 7 * DAY
	end
	return { name = FALLBACK_NAME, starts = starts, ends = starts + FALLBACK_LENGTH }
end

local function ReadEvent()
	needsRead = false
	-- The calendar's clock has no seconds, so it only corrects the other one, to
	-- the nearest quarter hour.
	local today = C_DateAndTime.GetCurrentCalendarTime()
	local difference = FromCalendar(today) - C_DateAndTime.GetServerTimeLocal()
	clockOffset = math.floor(difference / 900 + 0.5) * 900

	local now = Now()
	event = FindInCalendar(today, now) or (event and event.index and event.ends > now and event) or FromSchedule(now)
	frame.name:SetText(LINK_FONT_COLOR:WrapTextInColorCode("[" .. event.name .. "]"))
end

local function FormatLeft(seconds)
	local days, hours = math.floor(seconds / DAY), math.floor(seconds % DAY / 3600)
	local minutes = math.floor(seconds % 3600 / 60)
	if days > 0 then
		return ("%dd %dh %02dm"):format(days, hours, minutes)
	elseif hours > 0 then
		return ("%d:%02d:%02d"):format(hours, minutes, seconds % 60)
	end
	return ("%d:%02d"):format(minutes, seconds % 60)
end

local shownText, shownColor

local function Show(text, color, isBig)
	if color ~= shownColor then
		shownColor = color
		frame.timer:SetFont(STANDARD_TEXT_FONT, isBig and TIMER_SIZE * 2 or TIMER_SIZE, "OUTLINE")
		frame.timer:SetTextColor(color[1], color[2], color[3])
	end
	if text ~= shownText then
		shownText = text
		frame.timer:SetText(text)
	end
end

local function Update()
	if db.hidden then
		return
	end
	if needsRead or Now() >= event.ends then
		ReadEvent()
	end
	local now = Now()
	local left = event.starts - now
	if left <= 0 then
		Show("On now - " .. FormatLeft(event.ends - now) .. " left", GREEN, false)
	elseif left <= RED_AT then
		Show(FormatLeft(left), RED, true)
	elseif left <= BIG_AT then
		Show(FormatLeft(left), ORANGE, true)
	else
		Show(FormatLeft(left), WHITE, false)
	end
end

-- Click opens the event in the calendar, shift-click links it in chat.
local function OnClick(_, button)
	if not event.index then
		return
	end
	local offset = MonthOffset(event.year, event.month)
	if IsModifiedClick("CHATLINK") then
		local link = GetCalendarEventLink(offset, event.day, event.index)
		if link then
			ChatFrameUtil.InsertLink(LINK_FONT_COLOR:WrapTextInColorCode(link))
		end
	else
		local link = ("calendarEvent:%d:%d:%d"):format(offset, event.day, event.index)
		SetItemRef(link, event.name, button)
	end
end

local function CreateTimer()
	frame = CreateFrame("Button", "FishermanTournamentFrame", UIParent)
	frame:SetSize(230, 44)
	frame:SetPoint("TOPRIGHT", BuffFrame, "TOPLEFT", -10, 0)
	frame:SetScript("OnClick", OnClick)
	frame.name = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	frame.name:SetPoint("TOPRIGHT")
	frame.timer = frame:CreateFontString(nil, "OVERLAY")
	frame.timer:SetPoint("TOPRIGHT", frame.name, "BOTTOMRIGHT", 0, -2)
	frame.timer:SetFont(STANDARD_TEXT_FONT, TIMER_SIZE, "OUTLINE")

	frame:RegisterEvent("CALENDAR_UPDATE_EVENT_LIST")
	frame:SetScript("OnEvent", function()
		needsRead = true
	end)
end

function ns.ToggleTournament()
	db.hidden = not db.hidden
	frame:SetShown(not db.hidden)
	Update()
	return not db.hidden
end

function ns.StartTournament(saved)
	db = saved
	CreateTimer()
	frame:SetShown(not db.hidden)
	C_Calendar.OpenCalendar() -- asks the server for the events; the answer is the event above
	Update()
	C_Timer.NewTicker(1, Update)
end
