-- RFC 5545 §3.8.5.3 recurrence examples, expanded by events.list against a mock CalDAV server.
-- Each example is one event whose SUMMARY names it; a call serves only the examples it names.
local NY = "America/New_York"
local VECTORS = {
	daily10 = {"19970902T090000", "FREQ=DAILY;COUNT=10"},
	dailyUntil = {"19970902T090000", "FREQ=DAILY;UNTIL=19971224T000000Z"},
	everyOtherDay = {"19970902T090000", "FREQ=DAILY;INTERVAL=2"},
	every10Days = {"19970902T090000", "FREQ=DAILY;INTERVAL=10;COUNT=5"},
	januaryDays = {"19980101T090000", "FREQ=YEARLY;UNTIL=20000131T140000Z;BYMONTH=1;BYDAY=SU,MO,TU,WE,TH,FR,SA"},
	weekly10 = {"19970902T090000", "FREQ=WEEKLY;COUNT=10"},
	tueThu = {"19970902T090000", "FREQ=WEEKLY;UNTIL=19971007T000000Z;WKST=SU;BYDAY=TU,TH"},
	monWedFri = {"19970901T090000", "FREQ=WEEKLY;INTERVAL=2;UNTIL=19971224T000000Z;WKST=SU;BYDAY=MO,WE,FR"},
	firstFriday = {"19970905T090000", "FREQ=MONTHLY;COUNT=10;BYDAY=1FR"},
	secondLastMonday = {"19970922T090000", "FREQ=MONTHLY;COUNT=6;BYDAY=-2MO"},
	thirdLastDay = {"19970928T090000", "FREQ=MONTHLY;BYMONTHDAY=-3"},
	tuesdaysEveryOtherMonth = {"19970902T090000", "FREQ=MONTHLY;INTERVAL=2;BYDAY=TU"},
	juneJuly = {"19970610T090000", "FREQ=YEARLY;COUNT=10;BYMONTH=6,7"},
	twentiethMonday = {"19970519T090000", "FREQ=YEARLY;BYDAY=20MO"},
	week20Monday = {"19970512T090000", "FREQ=YEARLY;BYWEEKNO=20;BYDAY=MO"},
	fridayThe13th = {"19970902T090000", "FREQ=MONTHLY;BYDAY=FR;BYMONTHDAY=13", "19970902T090000"},
	saturdayAfterSunday = {"19970913T090000", "FREQ=MONTHLY;BYDAY=SA;BYMONTHDAY=7,8,9,10,11,12,13"},
	electionDay = {"19961105T090000", "FREQ=YEARLY;INTERVAL=4;BYMONTH=11;BYDAY=TU;BYMONTHDAY=2,3,4,5,6,7,8"},
	thirdTueWedThu = {"19970904T090000", "FREQ=MONTHLY;COUNT=3;BYDAY=TU,WE,TH;BYSETPOS=3"},
	secondLastWeekday = {"19970929T090000", "FREQ=MONTHLY;BYDAY=MO,TU,WE,TH,FR;BYSETPOS=-2"},
	every15Minutes = {"19970902T090000", "FREQ=MINUTELY;INTERVAL=15;COUNT=6"},
	every90Minutes = {"19970902T090000", "FREQ=MINUTELY;INTERVAL=90;COUNT=4"},
	every20MinutesDaily = {"19970902T090000", "FREQ=DAILY;BYHOUR=9,10,11,12,13,14,15,16;BYMINUTE=0,20,40"},
	weekStartMonday = {"19970805T090000", "FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=MO"},
	weekStartSunday = {"19970805T090000", "FREQ=WEEKLY;INTERVAL=2;COUNT=4;BYDAY=TU,SU;WKST=SU"},
	skipInvalidDates = {"20070115T090000", "FREQ=MONTHLY;BYMONTHDAY=15,30;COUNT=5"},
	everyMinute = {"20261201T000000", "FREQ=MINUTELY"},
}

local DISCOVERY = {
	["PROPFIND https://dav.example.com/.well-known/caldav"] = {207, [[<d:multistatus xmlns:d="DAV:"><d:response><d:href>/.well-known/caldav</d:href><d:propstat><d:prop><d:current-user-principal><d:href>/principals/alice/</d:href></d:current-user-principal></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>]]},
	["PROPFIND https://dav.example.com/principals/alice/"] = {207, [[<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/principals/alice/</d:href><d:propstat><d:prop><c:calendar-home-set><d:href>/calendars/alice/</d:href></c:calendar-home-set><c:calendar-user-address-set><d:href>mailto:alice@example.com</d:href></c:calendar-user-address-set></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>]]},
	["PROPFIND https://dav.example.com/calendars/alice/"] = {207, [[<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav"><d:response><d:href>/calendars/alice/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response><d:response><d:href>/calendars/alice/home/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/><c:calendar/></d:resourcetype><d:displayname>Home</d:displayname></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>]]},
}

-- An Outlook series: a Windows zone name defined by its own VTIMEZONE.
local OUTLOOK = {"BEGIN:VCALENDAR", "VERSION:2.0", "BEGIN:VTIMEZONE", "TZID:Romance Standard Time",
	"BEGIN:STANDARD", "DTSTART:16010101T030000", "TZOFFSETFROM:+0200", "TZOFFSETTO:+0100", "RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=10", "END:STANDARD",
	"BEGIN:DAYLIGHT", "DTSTART:16010101T020000", "TZOFFSETFROM:+0100", "TZOFFSETTO:+0200", "RRULE:FREQ=YEARLY;BYDAY=-1SU;BYMONTH=3", "END:DAYLIGHT",
	"END:VTIMEZONE", "BEGIN:VEVENT", "UID:outlookDaily", "SUMMARY:outlookDaily", "DTSTART;TZID=Romance Standard Time:20250101T090000",
	"DURATION:PT30M", "RRULE:FREQ=DAILY", "END:VEVENT", "END:VCALENDAR"}

local function ics(name: string): string
	if name == "outlookDaily" then return table.concat(OUTLOOK, "\r\n") .. "\r\n" end
	local vector = VECTORS[name]
	local lines = {"BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//Fixture//EN", "BEGIN:VEVENT", "UID:" .. name,
		"DTSTAMP:19970901T130000Z", "SUMMARY:" .. name, "DTSTART;TZID=" .. NY .. ":" .. vector[1],
		"DURATION:PT1H", "RRULE:" .. vector[2]}
	if vector[3] then table.insert(lines, "EXDATE;TZID=" .. NY .. ":" .. vector[3]) end
	table.insert(lines, "END:VEVENT")
	table.insert(lines, "END:VCALENDAR")
	return table.concat(lines, "\r\n") .. "\r\n"
end

local function report(): string
	local parts = {[[<d:multistatus xmlns:d="DAV:" xmlns:c="urn:ietf:params:xml:ns:caldav">]]}
	for _, name in serving do
		table.insert(parts, "<d:response><d:href>/calendars/alice/home/" .. name .. ".ics</d:href><d:propstat><d:prop><d:getetag>\"1\"</d:getetag><c:calendar-data>"
			.. string.gsub(ics(name), "&", "&amp;") .. "</c:calendar-data></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>")
	end
	table.insert(parts, "</d:multistatus>")
	return table.concat(parts)
end

return {
	scenario = {publisher = {}, config = {server = "dav.example.com"}, auth_method = "password",
		auth_config = {username = "alice@example.com", password = "fixture-app-password"}},
	configure = function()
		serving = {}
		http = {request = function(req)
			local key = req.method .. " " .. req.url
			if req.method == "REPORT" then
				assert(req.url == "https://dav.example.com/calendars/alice/home/", req.url)
				return fixture.operation({statusCode = 207, headers = {}, body = fixture.reader(report())})
			end
			local reply = DISCOVERY[key]
			assert(reply, "unexpected request " .. key)
			return fixture.operation({statusCode = reply[1], headers = {}, body = fixture.reader(reply[2])})
		end}
	end,
	run = function(c)
		-- Lists the dtstart wall times of each named example's occurrences in [from, to).
		local function expand(names: {string}, from: string, to: string): {[string]: {string}}
			serving = names
			local found: {[string]: {string}} = {}
			for _, name in names do found[name] = {} end
			for _, item in c.events.list({start = from, ["end"] = to, timeZone = NY}) do
				assert(item.dtstart.tzid == NY and item["recurrence-id"].value == item.dtstart.value, item.summary)
				table.insert(found[item.summary], item.dtstart.value)
			end
			return found
		end
		local function check(found: {string}, expected: {string}, name: string)
			for index, value in expected do
				assert(found[index] == value, name .. " occurrence " .. index .. ": " .. tostring(found[index]) .. ", expected " .. value)
			end
			assert(#found == #expected, name .. ": " .. #found .. " occurrences, expected " .. #expected .. ": " .. table.concat(found, " "))
		end
		local function days(list: {string}, time: string?): {string}
			local out = {}
			for _, day in list do table.insert(out, day .. "T" .. (time or "09:00:00")) end
			return out
		end

		local bounded = {"daily10", "dailyUntil", "every10Days", "januaryDays", "weekly10", "tueThu", "monWedFri", "firstFriday",
			"secondLastMonday", "juneJuly", "thirdTueWedThu", "every15Minutes", "every90Minutes", "weekStartMonday",
			"weekStartSunday", "skipInvalidDates"}
		local found = expand(bounded, "1996-01-01T00:00:00", "2008-01-01T00:00:00")
		check(found.daily10, days({"1997-09-02", "1997-09-03", "1997-09-04", "1997-09-05", "1997-09-06", "1997-09-07", "1997-09-08", "1997-09-09", "1997-09-10", "1997-09-11"}), "daily10")
		assert(#found.dailyUntil == 113 and found.dailyUntil[113] == "1997-12-23T09:00:00", "dailyUntil")
		check(found.every10Days, days({"1997-09-02", "1997-09-12", "1997-09-22", "1997-10-02", "1997-10-12"}), "every10Days")
		assert(#found.januaryDays == 93 and found.januaryDays[1] == "1998-01-01T09:00:00" and found.januaryDays[32] == "1999-01-01T09:00:00" and found.januaryDays[93] == "2000-01-31T09:00:00", "januaryDays")
		assert(#found.weekly10 == 10 and found.weekly10[10] == "1997-11-04T09:00:00", "weekly10")
		check(found.tueThu, days({"1997-09-02", "1997-09-04", "1997-09-09", "1997-09-11", "1997-09-16", "1997-09-18", "1997-09-23", "1997-09-25", "1997-09-30", "1997-10-02"}), "tueThu")
		check(found.monWedFri, days({"1997-09-01", "1997-09-03", "1997-09-05", "1997-09-15", "1997-09-17", "1997-09-19", "1997-09-29", "1997-10-01", "1997-10-03",
			"1997-10-13", "1997-10-15", "1997-10-17", "1997-10-27", "1997-10-29", "1997-10-31", "1997-11-10", "1997-11-12", "1997-11-14", "1997-11-24", "1997-11-26",
			"1997-11-28", "1997-12-08", "1997-12-10", "1997-12-12", "1997-12-22"}), "monWedFri")
		check(found.firstFriday, days({"1997-09-05", "1997-10-03", "1997-11-07", "1997-12-05", "1998-01-02", "1998-02-06", "1998-03-06", "1998-04-03", "1998-05-01", "1998-06-05"}), "firstFriday")
		check(found.secondLastMonday, days({"1997-09-22", "1997-10-20", "1997-11-17", "1997-12-22", "1998-01-19", "1998-02-16"}), "secondLastMonday")
		check(found.juneJuly, days({"1997-06-10", "1997-07-10", "1998-06-10", "1998-07-10", "1999-06-10", "1999-07-10", "2000-06-10", "2000-07-10", "2001-06-10", "2001-07-10"}), "juneJuly")
		check(found.thirdTueWedThu, days({"1997-09-04", "1997-10-07", "1997-11-06"}), "thirdTueWedThu")
		check(found.every15Minutes, {"1997-09-02T09:00:00", "1997-09-02T09:15:00", "1997-09-02T09:30:00", "1997-09-02T09:45:00", "1997-09-02T10:00:00", "1997-09-02T10:15:00"}, "every15Minutes")
		check(found.every90Minutes, {"1997-09-02T09:00:00", "1997-09-02T10:30:00", "1997-09-02T12:00:00", "1997-09-02T13:30:00"}, "every90Minutes")
		check(found.weekStartMonday, days({"1997-08-05", "1997-08-10", "1997-08-19", "1997-08-24"}), "weekStartMonday")
		check(found.weekStartSunday, days({"1997-08-05", "1997-08-17", "1997-08-19", "1997-08-31"}), "weekStartSunday")
		check(found.skipInvalidDates, days({"2007-01-15", "2007-01-30", "2007-02-15", "2007-03-15", "2007-03-30"}), "skipInvalidDates")

		check(expand({"thirdLastDay"}, "1997-09-01T00:00:00", "1998-03-01T00:00:00").thirdLastDay,
			days({"1997-09-28", "1997-10-29", "1997-11-28", "1997-12-29", "1998-01-29", "1998-02-26"}), "thirdLastDay")
		check(expand({"tuesdaysEveryOtherMonth"}, "1997-09-01T00:00:00", "1998-02-01T00:00:00").tuesdaysEveryOtherMonth,
			days({"1997-09-02", "1997-09-09", "1997-09-16", "1997-09-23", "1997-09-30", "1997-11-04", "1997-11-11", "1997-11-18", "1997-11-25",
				"1998-01-06", "1998-01-13", "1998-01-20", "1998-01-27"}), "tuesdaysEveryOtherMonth")
		check(expand({"twentiethMonday", "week20Monday", "fridayThe13th", "electionDay"}, "1996-01-01T00:00:00", "2001-01-01T00:00:00").twentiethMonday,
			days({"1997-05-19", "1998-05-18", "1999-05-17", "2000-05-15"}), "twentiethMonday")
		found = expand({"week20Monday", "fridayThe13th", "electionDay"}, "1996-01-01T00:00:00", "2001-01-01T00:00:00")
		check(found.week20Monday, days({"1997-05-12", "1998-05-11", "1999-05-17", "2000-05-15"}), "week20Monday")
		check(found.fridayThe13th, days({"1998-02-13", "1998-03-13", "1998-11-13", "1999-08-13", "2000-10-13"}), "fridayThe13th")
		check(found.electionDay, days({"1996-11-05", "2000-11-07"}), "electionDay")
		check(expand({"saturdayAfterSunday"}, "1997-09-01T00:00:00", "1998-07-01T00:00:00").saturdayAfterSunday,
			days({"1997-09-13", "1997-10-11", "1997-11-08", "1997-12-13", "1998-01-10", "1998-02-07", "1998-03-07", "1998-04-11", "1998-05-09", "1998-06-13"}), "saturdayAfterSunday")
		check(expand({"secondLastWeekday"}, "1997-09-01T00:00:00", "1998-04-01T00:00:00").secondLastWeekday,
			days({"1997-09-29", "1997-10-30", "1997-11-27", "1997-12-30", "1998-01-29", "1998-02-26", "1998-03-30"}), "secondLastWeekday")
		found = expand({"every20MinutesDaily"}, "1997-09-02T00:00:00", "1997-09-03T00:00:00")
		assert(#found.every20MinutesDaily == 24 and found.every20MinutesDaily[2] == "1997-09-02T09:20:00" and found.every20MinutesDaily[24] == "1997-09-02T16:40:00", "every20MinutesDaily")
		-- An endless series reaches 2027 without walking every day since 1997.
		check(expand({"everyOtherDay"}, "2027-01-01T00:00:00", "2027-01-07T00:00:00").everyOtherDay, days({"2027-01-02", "2027-01-04", "2027-01-06"}), "everyOtherDay")

		-- Outlook's zone, read from its VTIMEZONE: 09:00 is 08:00Z before the change to summer time on
		-- 29 March 2026 and 07:00Z after it, for every day of a series that started a year earlier.
		serving = {"outlookDaily"}
		local busy = c.calendars.freeBusy({start = "2026-03-27T00:00:00Z", ["end"] = "2026-04-01T00:00:00Z"}).freebusy
		local starts = {}
		for _, period in busy do table.insert(starts, period.start) end
		assert(table.concat(starts, " ") == "2026-03-27T08:00:00Z 2026-03-28T08:00:00Z 2026-03-29T07:00:00Z 2026-03-30T07:00:00Z 2026-03-31T07:00:00Z", json.encode(busy))
		assert(#c.events.list({start = "2026-12-01T00:00:00Z", ["end"] = "2027-01-01T00:00:00Z"}) == 31, "a month of an Outlook series")

		-- Stored events list once, however many occurrences the range holds.
		serving = {"everyOtherDay"}
		local stored = c.events.list({start = "2026-01-01T00:00:00Z", ["end"] = "2030-01-01T00:00:00Z", expand = false})
		assert(#stored == 1 and stored[1].rrule == "FREQ=DAILY;INTERVAL=2" and stored[1].dtstart.value == "1997-09-02T09:00:00", json.encode(stored))

		-- A series too dense for the range fails with the limit instead of returning part of it.
		check(expand({"everyMinute"}, "2026-12-01T00:00:00", "2026-12-01T00:10:00").everyMinute, {"2026-12-01T00:00:00", "2026-12-01T00:01:00", "2026-12-01T00:02:00",
			"2026-12-01T00:03:00", "2026-12-01T00:04:00", "2026-12-01T00:05:00", "2026-12-01T00:06:00", "2026-12-01T00:07:00", "2026-12-01T00:08:00", "2026-12-01T00:09:00"}, "everyMinute")
		serving = {"everyMinute"}
		for _, range in {{"2026-12-01T00:00:00Z", "2026-12-02T00:00:00Z", "more than 1000 events"}, {"2026-12-01T00:00:00Z", "2027-01-01T00:00:00Z", "repeats too often"}} do
			local ok, err = pcall(c.events.list, {start = range[1], ["end"] = range[2]})
			assert(not ok and string.find(tostring(err), range[3], 1, true), tostring(err))
		end
	end,
}
