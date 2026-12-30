local savedFile = require("lib/filesystem/saved.luau")
-- iCloud for the connected Apple Account: calendars over CalDAV (RFC 4791) with iCalendar
-- (RFC 5545), and iCloud Mail over IMAP and SMTP. Arguments and results keep CalDAV's, iCalendar's
-- and the mail layer's native names.

-- This bundle's calendar settings. The CalDAV layer below reads only SERVICE, ABOUT, SIGN_IN,
-- STARTS, EXAMPLE and reach().
local SERVICE = "iCloud"
local ABOUT = "iCloud for the connected Apple Account: its calendars over CalDAV (RFC 4791)" .. (if houston.allows("mail:read") then ", and iCloud Mail in the mail namespace." else ".")
-- A calendar's href in help examples.
local EXAMPLE = "https://p01-caldav.icloud.com/123456789/calendars/home/"
local SIGN_IN = "Check that the username is the Apple Account email, not an alias, or create a new app-specific password at account.apple.com (Sign-In and Security, App-Specific Passwords) and update this connection: changing the Apple Account password revokes them all."
local STARTS: {string} = {"https://caldav.icloud.com/"}

local function partition(host: string): boolean
	return string.match(host, "^p%d+%-caldav%.icloud%.com$") ~= nil
end

-- iCloud serves an account's calendars from a partition host such as p49-caldav.icloud.com, and
-- sometimes names caldav.icloud.com in that host's replies; such addresses stay on the current host.
local function reach(host: string, current: string): string?
	if partition(host) then return host end
	if host == "caldav.icloud.com" then return if partition(current) then current else host end
	return nil
end

-- Request layer shared verbatim by the IMAP mail connectors; Hub runs each copy against every
-- consumer's fixtures. The native imap.command validates options, encodes message IDs and decodes
-- MIME, so each operation forwards one command and documents it. mailNamespace(settings) returns
-- the operations and their help: settings.access names the manifest access row whose draft,
-- organize and send levels enable changes, and settings.about, one summary sentence, is the
-- help text's first paragraph. settings.from, when set, is the only sender address: drafts and
-- messages take it as their From, and sendDraft refuses a draft from any other address.
-- Consumers declare the mailbox_operations and sent_messages rate limits and the save_sent setting.
type MailOptions = {[string]: any}
type MailSettings = {access: string, about: string, from: string?}

local function mailNamespace(settings: MailSettings): MailOptions
	local function options(value: any): MailOptions
		if value == nil then return {} end
		assert(type(value) == "table", "opts must be an object")
		for key in value do assert(type(key) == "string", "opts must have named fields") end
		return table.clone(value)
	end

	local function command(name: string, args: MailOptions): any
		args.command = name
		if name == "send" or name == "sendDraft" then
			local saveSent = config.save_sent ~= false
			if name == "sendDraft" or args.inReplyTo ~= nil or saveSent then
				houston.rateLimit.consume("mailbox_operations")
			end
			houston.rateLimit.consume("sent_messages")
			args.saveSent = saveSent
		else
			-- Account search reserves its bounded folder work before accessing IMAP.
			local cost = 1
			if name == "searchMessages" then
				cost = 5
				if type(args.folders) == "table" and #args.folders > 0 then cost = math.min(#args.folders, cost) end
			end
			houston.rateLimit.consume("mailbox_operations", cost)
		end
		return await(imap.command(args))
	end

	-- Access grows from reads to drafts, mailbox organization and finally delivery.
	local DRAFTS = houston.allows(settings.access .. ":draft")
	local ORGANIZES = houston.allows(settings.access .. ":organize")
	local SENDS = houston.allows(settings.access .. ":send")

	local READ = {readOnlyHint = true, openWorldHint = true}
	local WRITE = {readOnlyHint = false, destructiveHint = false, idempotentHint = false, openWorldHint = true}
	local IDEMPOTENT_WRITE = {readOnlyHint = false, destructiveHint = false, idempotentHint = true, openWorldHint = true}
	local DESTRUCTIVE = {readOnlyHint = false, destructiveHint = true, idempotentHint = false, openWorldHint = true}
	local ID = {type = "string", minLength = 1, description = "An opaque message id as returned."}
	local DRAFT_ID = {type = "string", minLength = 1, description = "The draft's id."}
	local DRAFT_EXAMPLE = "3:1:Drafts"
	local FOLDER = {type = "string", minLength = 1, description = "A folder id from listMailFolders or a role: inbox, sent, drafts, trash, junk, archive or all."}
	local DATE = {type = "string", pattern = "^[0-9]{4}-[0-9]{2}-[0-9]{2}$", description = "A YYYY-MM-DD date."}
	local BODY_LIMITS = {
		maxBodyBytes = {type = "integer", minimum = 0, maximum = 1048576, default = 32768, description = "Caps each body; 0 skips bodies for a cheap scan."},
		bodyFormat = {type = "string", enum = {"auto", "text", "html"}, default = "auto"},
	}
	local WRITE_NOTE = " A failed or interrupted change may already have applied: check with getMessages or listMessages before repeating it."

	-- The lowercased address of one 'ana@example.com' or 'Ana <ana@example.com>' value, else nil. A
	-- display name holds , ; : @ only inside quotes, so an address list never passes as one address.
	local function address(value: any): string?
		if type(value) ~= "string" then return nil end
		local name, inner = string.match(value, "^([^<>]*)<([^<>]*)>%s*$")
		if name ~= nil and string.find((string.gsub(name, "\"[^\"]*\"", "")), "[,;:@\"]") then return nil end
		local bare = string.lower(string.match(inner or value, "^%s*(.-)%s*$") :: string)
		return if string.match(bare, "^[^%s,;:<>\"()@]+@[^%s,;:<>\"()@]+$") then bare else nil
	end
	-- With settings.from, SENDER, its normalized address, is the only sender and the From of drafts and
	-- messages that name none; a configured value that is not one address refuses every sender.
	local CONFIGURED = settings.from
	local SENDER = if CONFIGURED ~= nil then address(CONFIGURED) else nil
	local function sender(operation: string, from: any): any
		if CONFIGURED == nil then return from end
		if SENDER == nil then error(operation .. ": the connection's sender address, " .. CONFIGURED .. ", is not one email address; correct it in the connection's settings") end
		if from == nil then return SENDER end
		if address(from) ~= SENDER then error(operation .. ": from must be " .. SENDER) end
		return from
	end
	local SHOWN = SENDER or CONFIGURED
	local FROM_NOTE = if SHOWN then "from is always " .. SHOWN .. ", the default; it may add a display name, as in 'Your Name <" .. SHOWN .. ">'." else "from defaults to the account's address when its username is one."

	local help = {
		text = table.concat({
			settings.about,
			"Operations take one named options object and return plain data; Read exposes reads, Draft adds draft management, Organize adds message and folder management, and Send adds sending." .. (if SHOWN then " Drafts and sent mail are always from " .. SHOWN .. "." else ""),
			"Message IDs are opaque strings tied to their folder: keep them as returned. They change when a message moves, and IDs from before a server reset fail clearly instead of matching another message. Folders are folder ids from listMailFolders or roles (inbox, sent, drafts, trash, junk, archive, all); an exact folder name wins over a role.",
			"Call sequentially rather than in parallel. Mailbox operations and send attempts have separate connection and user budgets. Each send may also access IMAP for reply threading, saved drafts or Sent copies. SMTP uses the configured provider's authenticated server. Never automatically retry an ambiguous send.",
			"Find mail with searchMessages and read a match with getMessage. To enumerate IDs in one folder, use listMessages, then getMessages in batches of at most 50.",
		}, "\n\n"),
		functions = {} :: {[string]: any},
	}
	local mail: MailOptions = {help = help}

	help.functions.listMailFolders = {
		description = "Lists the account's folders. Returns {{id, name, parentId?, role?, selectable, specialUse, totalEmails?, unreadEmails?}} sorted by id. id is the full folder name, such as 'INBOX' or 'Archive/2026'; role is inbox, sent, drafts, trash, junk, archive or all. selectable=false identifies containers that cannot be searched. specialUse lists normalized special-use roles reported by the server, including all and flagged for aggregate folders. Counts appear when the server reports them in its folder list.",
		inputSchema = {type = "object", properties = {}, additionalProperties = false, examples = {{}}},
		annotations = READ,
	}
	function mail.listMailFolders(...: any): any
		local input = ...
		assert(select("#", ...) <= 1 and (input == nil or type(input) == "table" and next(input) == nil), "listMailFolders takes no options")
		return command("list", {})
	end

	local ONE_ADDRESS = {anyOf = {{type = "string"}, {type = "array", maxItems = 1, items = {type = "string"}}} :: {any}}
	help.functions.listMessages = {
		description = "Lists message IDs in one folder (default INBOX), most recently added first. Returns {messages={{id}}, nextPageToken?}. Filters are combined with AND. Header filters use substring matching; text searches headers and body with server-dependent word matching and case handling. This is not Gmail query syntax. since and before compare the day the server received the message: since includes that day, before excludes it. unread and flagged filter by state when true or false. Pass nextPageToken as pageToken, repeating the same folder and filters, until it is absent. IDs only: read them with getMessages in batches of at most 50, or use searchMessages for summaries and account-wide search.",
		inputSchema = {
			type = "object",
			properties = {
				folder = {type = "string", default = "INBOX", description = FOLDER.description},
				from = {type = "string"}, to = ONE_ADDRESS, cc = ONE_ADDRESS, subject = {type = "string"},
				text = {type = "string", description = "Searches headers and body."},
				since = DATE, before = DATE,
				unread = {type = "boolean"}, flagged = {type = "boolean"},
				maxResults = {type = "integer", minimum = 1, maximum = 500, default = 100},
				pageToken = {type = "string", description = "nextPageToken from the previous page."},
			},
			additionalProperties = false,
			examples = {{folder = "INBOX", unread = true, maxResults = 50}, {folder = "Archive/2026", from = "alice@example.com", since = "2026-11-01", before = "2026-12-01"}} :: {any},
		},
		annotations = READ,
	}
	function mail.listMessages(input: any): any
		return command("search", options(input))
	end

	-- imap.command bounds filter strings at 4096 bytes; maxLength counts characters, so it is never stricter.
	local TEXT_LEAF = {type = "string", minLength = 1, maxLength = 4096}
	local KEYWORD = {type = "string", pattern = "^[A-Za-z0-9$_.+\\-]+$", maxLength = 4096, description = "An IMAP keyword such as $Important, not a \\-prefixed system flag."}
	-- Nested filters must not be empty; the top-level filter may be.
	local CHILD = {["$ref"] = "#/$defs/filter", minProperties = 1}
	local FILTER = {
		type = "object",
		description = "Fields combine with AND; all, any and not nest, at most 8 levels and 64 clauses.",
		properties = {
			all = {type = "array", minItems = 1, items = CHILD, description = "Every child filter must match."},
			any = {type = "array", minItems = 1, items = CHILD, description = "At least one child filter must match."},
			["not"] = {["$ref"] = "#/$defs/filter", minProperties = 1, description = "Excludes messages matching the child filter."},
			from = TEXT_LEAF, to = TEXT_LEAF, cc = TEXT_LEAF, bcc = TEXT_LEAF, subject = TEXT_LEAF,
			text = {type = "string", minLength = 1, maxLength = 4096, description = "Headers and body."},
			body = {type = "string", minLength = 1, maxLength = 4096, description = "Body only."},
			header = {
				type = "object",
				minProperties = 1,
				propertyNames = {pattern = "^[!-9;-~]+$", maxLength = 4096},
				additionalProperties = {type = "string", maxLength = 4096},
				description = "Header name to substring; an empty value tests presence.",
			},
			since = DATE, before = DATE, on = DATE, sentSince = DATE, sentBefore = DATE, sentOn = DATE,
			unread = {type = "boolean"}, flagged = {type = "boolean"}, answered = {type = "boolean"}, draft = {type = "boolean"}, deleted = {type = "boolean"},
			larger = {type = "integer", minimum = 1, description = "Exclusive lower size bound in bytes."},
			smaller = {type = "integer", minimum = 1, description = "Exclusive upper size bound in bytes."},
			keyword = KEYWORD, notKeyword = KEYWORD,
		},
		additionalProperties = false,
	}
	help.functions.searchMessages = {
		description = table.concat({
			"Searches the account or chosen folders for messages, with summaries. Returns {scope, order, messages, complete, coverage={searched, excluded={{folder, reason}}, failed={{folder, error}}, pending}, nextPageToken?}. Use this to find mail. Omit folders to search the account's selectable folders, excluding identified junk and trash folders; exclusions are reported. includeJunk and includeTrash opt into those folders. Aggregate folders such as All Mail are included so archived mail is not missed; they may also expose copies from excluded folders. To target folders, pass a nonempty list of exact folder ids or roles, e.g. folders={'inbox','sent'}; explicitly selected folders are searched even when normally excluded. scope is 'account' or 'folders'.",
			"Results contain id, folder, subject, from, to, cc, bcc, replyTo, date, receivedAt, flags, size, messageId and inReplyTo, without bodies or attachments. Reading leaves unread mail unread. Use getMessage/getMessages for selected bodies.",
			"order='folderThenNewestAdded': folders are traversed deterministically and messages within each folder have descending UIDs. This is not global received-date, sent-date or relevance order. Copies in different folders have distinct ids and may both appear.",
			"Each page visits at most 5 folders. Repeat the same options with nextPageToken as pageToken until no token remains, even when messages is empty: local opts = {filter={text='invoice'}, maxResults=25}; local page = searchMessages(opts); if page.nextPageToken then opts.pageToken = page.nextPageToken; page = searchMessages(opts) end. Inspect each page's messages and coverage. coverage lists searched, excluded, failed and pending folders. complete=true means no folders remain pending or failed; no token with complete=false means inspect failed folders. Require complete before reporting an exhaustive result. Exclusions describe folders not traversed, not a guarantee that their messages are absent from aggregate folders. A partial or failed search cannot establish that an email does not exist. Changes to the selected folder inventory or server UID numbering invalidate the token: restart the search. New mail and flag changes during pagination may also require a fresh search.",
			"filter fields combine with AND. all={filters} requires every child, any={filters} requires at least one, and ['not']=filter excludes a child; these may nest. Leaves: from, to, cc, bcc, subject, text (headers and body), body (body only), header={['Header-Name']='value'}, since, before, on, sentSince, sentBefore, sentOn, unread, flagged, answered, draft, deleted, larger, smaller, keyword, notKeyword. Address/text/keyword values are strings; state fields are booleans; larger/smaller are exclusive size bounds in bytes. Dates are YYYY-MM-DD: since is inclusive, before exclusive, on matches one day; sent-prefixed filters use the message Date header, others the server's received date, ignoring time and timezone. Header values match substrings; an empty header value tests header presence. Text matching and non-ASCII case handling depend on the server. Search terms are not parsed as Gmail operators; use any/all for alternatives or separate words. Attachment filenames/content, fuzzy matching and thread-wide matching are not supported.",
			"If a complete search finds no matches, relax uncertain words or dates, use any for alternate senders/subjects, or include junk/trash. For the newest mail by date, narrow the date range and inspect the returned dates; do not infer global recency from result position.",
			"A search reserves 5 mailbox-operation units, or min(number of explicitly requested folders, 5); reservations are not refunded when fewer folders are visited.",
		}, "\n\n"),
		inputSchema = {
			type = "object",
			properties = {
				folders = {type = "array", minItems = 1, maxItems = 1000, items = {type = "string", minLength = 1, maxLength = 1024, pattern = "^[^\\x00\\r\\n]+$", description = FOLDER.description}, description = "Exact folder ids or roles, each at most 1024 bytes; omit to search the account."},
				includeJunk = {type = "boolean", default = false},
				includeTrash = {type = "boolean", default = false},
				filter = {["$ref"] = "#/$defs/filter"},
				maxResults = {type = "integer", minimum = 1, maximum = 50, default = 25},
				pageToken = {type = "string", description = "nextPageToken from the previous page, with the same other options."},
			},
			additionalProperties = false,
			["$defs"] = {filter = FILTER},
			examples = {
				{filter = {all = {{any = {{from = "alice@example.com"}, {from = "bob@example.com"}}}, {subject = "invoice"}, {since = "2026-11-01"}} :: {any}}, maxResults = 25},
				{folders = {"inbox", "sent"}, filter = {text = "invoice", ["not"] = {draft = true}}},
			} :: {any},
		},
		annotations = READ,
	}
	function mail.searchMessages(input: any): any
		return command("searchMessages", options(input))
	end

	help.functions.getMessages = {
		description = "Reads 1 to 50 messages with bodies and attachment details. Returns messages in the order of ids, each {id, folder, flags, date, receivedAt, size, subject, from, to, cc, bcc, replyTo, messageId, inReplyTo, body, bodyTruncated, attachments={{id, filename, mimeType, size, inline, contentId}}}. IDs × maxBodyBytes must be at most 3.5 MiB; the whole reply, as JSON, must stay under 4 MiB. An attachment's size is as stored on the server, about a third above the file's size for base64. bodyFormat: auto (default) chooses nonblank decoded plain text, then an HTML alternative; text or html selects only that format, preserving whitespace and returning an empty string if missing. Whitespace is ignored only when deciding emptiness. A truncated whitespace prefix is not considered empty. maxBodyBytes caps body (default 32768, at most 1048576; 0 skips bodies for a cheap scan) and bodyTruncated reports a cut. flags are IMAP flags such as \\Seen (read), \\Flagged and \\Answered. Reading never marks a message read.",
		inputSchema = {
			type = "object",
			properties = {
				ids = {type = "array", minItems = 1, maxItems = 50, items = ID},
				maxBodyBytes = BODY_LIMITS.maxBodyBytes,
				bodyFormat = BODY_LIMITS.bodyFormat,
			},
			required = {"ids"},
			additionalProperties = false,
			examples = {{ids = {"7:42:INBOX", "7:43:INBOX"}, maxBodyBytes = 8192}, {ids = {"7:42:INBOX"}, maxBodyBytes = 0}},
		},
		annotations = READ,
	}
	function mail.getMessages(input: any): any
		return command("fetch", options(input))
	end

	help.functions.getMessage = {
		description = "Reads one message. Returns it shaped like a getMessages item; maxBodyBytes and bodyFormat work as there.",
		inputSchema = {
			type = "object",
			properties = {id = ID, maxBodyBytes = BODY_LIMITS.maxBodyBytes, bodyFormat = BODY_LIMITS.bodyFormat},
			required = {"id"},
			additionalProperties = false,
			examples = {{id = "7:42:INBOX", maxBodyBytes = 32768}, {id = "7:42:INBOX", bodyFormat = "html"}} :: {any},
		},
		annotations = READ,
	}
	function mail.getMessage(input: any): any
		local args = options(input)
		local id = args.id
		assert(type(id) == "string" and id ~= "", "id must be a nonempty string")
		assert(args.ids == nil, "getMessage takes one id; use getMessages for several")
		args.id, args.ids = nil, {id}
		return command("fetch", args)[1]
	end

	help.functions.getAttachment = {
		description = "Saves an attachment to a session path, decoded. Returns {path, url, size, filename?, mimeType}; url is a signed Houston download link. attachmentId comes from a message's attachments. Never inline attachment bytes. The download must finish within 20 seconds.",
		inputSchema = {
			type = "object",
			properties = {
				messageId = {type = "string", minLength = 1, description = "The message's id (not its messageId header)."},
				attachmentId = {type = "string", pattern = "^[1-9][0-9]*(\\.[1-9][0-9]*)*$", description = "An id from the message's attachments."},
				path = {type = "string", minLength = 1, description = "Session file path to write."},
			},
			required = {"messageId", "attachmentId", "path"},
			additionalProperties = false,
			examples = {{messageId = "7:42:INBOX", attachmentId = "2", path = "files/report.pdf"}},
		},
		annotations = IDEMPOTENT_WRITE,
	}
	function mail.getAttachment(input: any): any
		local saved = command("download", options(input))
		saved.url = savedFile(saved.path).url
		return saved
	end

	local IDS = {type = "array", minItems = 1, maxItems = 1000, items = ID}
	local FLAG = {type = "string", pattern = "^\\\\?[A-Za-z0-9$_.+\\-]+$"}

	if ORGANIZES then
		help.functions.setFlags = {
			description = "Adds and removes flags on 1 to 1000 messages. Returns {ids}. add={'\\\\Seen'} marks read, remove={'\\\\Seen'} marks unread, add={'\\\\Flagged'} stars. Keywords such as $Important are allowed when the server accepts them. Fails without changes if an ID no longer exists." .. WRITE_NOTE,
			inputSchema = {
				type = "object",
				properties = {
					ids = IDS,
					add = {type = "array", items = FLAG, description = "Flags or keywords to add; \\Deleted is refused."},
					remove = {type = "array", items = FLAG, description = "Flags or keywords to remove."},
				},
				required = {"ids"},
				anyOf = {{required = {"add"}}, {required = {"remove"}}},
				additionalProperties = false,
				examples = {{ids = {"7:42:INBOX", "7:43:INBOX"}, add = {"\\Seen"}}, {ids = {"7:42:INBOX"}, add = {"\\Flagged"}, remove = {"\\Seen"}}},
			},
			annotations = IDEMPOTENT_WRITE,
		}
		function mail.setFlags(input: any): any
			return command("store", options(input))
		end

		help.functions.moveMessages = {
			description = "Moves 1 to 1000 messages to a folder id or role (trash, archive, junk...). Returns {folder, ids?}. Messages get new IDs in the destination: ids lists them in input order when the server reports them. Fails without changes if an ID no longer exists." .. WRITE_NOTE,
			inputSchema = {
				type = "object",
				properties = {ids = IDS, folder = FOLDER},
				required = {"ids", "folder"},
				additionalProperties = false,
				examples = {{ids = {"7:42:INBOX", "7:43:INBOX"}, folder = "archive"}},
			},
			annotations = DESTRUCTIVE,
		}
		function mail.moveMessages(input: any): any
			return command("move", options(input))
		end

		help.functions.trashMessages = {
			description = "Moves messages to the trash folder, like moveMessages with folder='trash'. Returns {folder, ids?}. Nothing is deleted permanently here, but many providers empty their trash automatically after some days." .. WRITE_NOTE,
			inputSchema = {
				type = "object",
				properties = {ids = IDS},
				required = {"ids"},
				additionalProperties = false,
				examples = {{ids = {"7:42:INBOX"}}},
			},
			annotations = DESTRUCTIVE,
		}
		function mail.trashMessages(input: any): any
			local args = options(input)
			assert(args.folder == nil, "trashMessages always moves to the trash folder")
			args.folder = "trash"
			return command("move", args)
		end

		help.functions.createFolder = {
			description = "Creates a folder at the top level or inside parent. Returns {id, name}. name cannot contain the folder separator. Some servers keep every folder inside INBOX: pass parent='INBOX' there.",
			inputSchema = {
				type = "object",
				properties = {
					name = {type = "string", minLength = 1, description = "The new folder's name, without the folder separator."},
					parent = FOLDER,
				},
				required = {"name"},
				additionalProperties = false,
				examples = {{name = "Receipts"}, {name = "Receipts", parent = "INBOX"}},
			},
			annotations = WRITE,
		}
		function mail.createFolder(input: any): any
			return command("create", options(input))
		end
	end

	local DRAFT_FIELDS = {"to", "cc", "bcc", "subject", "html", "from", "replyTo", "inReplyTo", "replyAll"}

	-- Copies the public draft fields, sends text as body (text is the search filter in imap.command) and flattens
	-- attachments into the parallel lists imap.command takes. updateDraft passes the draft it replaces as replace.
	local function compose(name: string, input: any, replacing: boolean): MailOptions
		local args = options(input)
		local id = args.id
		args.id = nil
		if replacing then
			assert(type(id) == "string" and id ~= "", "id must be a nonempty string")
		else
			assert(id == nil, name .. " takes no id")
		end
		assert(args.text == nil or type(args.text) == "string", "text must be a string")
		local out: MailOptions = {replace = id, body = args.text}
		args.text = nil
		for _, field in DRAFT_FIELDS do
			out[field], args[field] = args[field], nil
		end
		local files = args.attachments
		args.attachments = nil
		for key in args do error(name .. " has no " .. key .. " option") end
		out.from = sender(name, out.from)
		if files ~= nil then
			local count = 0
			for key in (if type(files) == "table" then files else {}) do
				assert(type(key) == "number", "attachments must be a list of paths or {path, filename?, mimeType?}")
				count += 1
			end
			assert(type(files) == "table" and count == #files, "attachments must be a list of paths or {path, filename?, mimeType?}")
			local paths: {string}, names: {string}, kinds: {string} = json.decode("[]"), json.decode("[]"), json.decode("[]")
			for _, item in files do
				local file = if type(item) == "string" then {path = item} else item
				assert(type(file) == "table" and type(file.path) == "string", "each attachment needs a path")
				for key in file do
					assert(key == "path" or key == "filename" or key == "mimeType", "attachments take path, filename and mimeType")
				end
				table.insert(paths, file.path)
				table.insert(names, file.filename or "")
				table.insert(kinds, file.mimeType or "")
			end
			out.attachmentPaths, out.attachmentNames, out.attachmentTypes = paths, names, kinds
		end
		return out
	end

	-- The composition fields shared by drafts and sending; updateDraft adds the draft's id.
	local ADDRESSES = {anyOf = {{type = "string"}, {type = "array", items = {type = "string"}}} :: {any}, description = "An address ('Ana <ana@example.com>') or an array of them."}
	local function composition(id: boolean): MailOptions
		local properties: MailOptions = {
			to = ADDRESSES, cc = ADDRESSES, bcc = ADDRESSES, replyTo = ADDRESSES,
			from = {type = "string", description = FROM_NOTE},
			subject = {type = "string"},
			text = {type = "string", description = "Plain-text body."},
			html = {type = "string", description = "HTML body."},
			inReplyTo = {type = "string", minLength = 1, description = "An id from listMessages or getMessages, not its messageId."},
			replyAll = {type = "boolean", description = "With inReplyTo, also copies the original's To and Cc (except you) into cc."},
			attachments = {
				type = "array",
				maxItems = 20,
				items = {anyOf = {
					{type = "string", minLength = 1},
					{type = "object", properties = {path = {type = "string", minLength = 1}, filename = {type = "string"}, mimeType = {type = "string"}}, required = {"path"}, additionalProperties = false},
				} :: {any}},
				description = "Session file paths or {path, filename?, mimeType?}.",
			},
		}
		if id then properties.id = DRAFT_ID end
		return properties
	end
	local DRAFT_NOTE = " to, cc, bcc and replyTo take an address ('Ana <ana@example.com>') or an array of them; " .. FROM_NOTE .. " text and/or html give the body. inReplyTo=<id from listMessages or getMessages, not its messageId> makes a reply: to, subject (Re:) and threading headers default from the original; replyAll=true also copies its To and Cc (except you) into cc. attachments={'path' or {path, filename?, mimeType?}} reads session files, at most 20 files and 6 MiB in all, and must finish within 20 seconds. Saved with the \\Draft and \\Seen flags; nothing is ever sent. id is absent when the server can't report it."
	local DRAFT_EXAMPLES = {
		{to = "Ana <ana@example.com>", subject = "Agenda", text = "Here is the agenda.", attachments = {"files/agenda.pdf"}},
		{inReplyTo = "7:42:INBOX", replyAll = true, text = "Thanks, see you then."},
	} :: {any}

	if DRAFTS then
		help.functions.createDraft = {
			description = "Saves a new draft in the drafts folder for the user to review and send. Returns {id?, folder, messageId}." .. DRAFT_NOTE .. WRITE_NOTE,
			inputSchema = {type = "object", properties = composition(false), additionalProperties = false, examples = DRAFT_EXAMPLES},
			annotations = WRITE,
		}
		function mail.createDraft(input: any): any
			return command("draft", compose("createDraft", input, false))
		end

		help.functions.updateDraft = {
			description = "Replaces a draft (a message flagged \\Draft or in the drafts folder) with a new version built from the given fields, so pass every field to keep. Returns {id?, folder, messageId}. It stays in its conversation (In-Reply-To and References are kept) and keeps its subject when none is given; inReplyTo moves it into that message's conversation instead. Saves the new version in the drafts folder first, then moves the old one to the trash. The draft gets a new id; fields work as in createDraft." .. WRITE_NOTE,
			inputSchema = {
				type = "object",
				properties = composition(true),
				required = {"id"},
				additionalProperties = false,
				examples = {{id = DRAFT_EXAMPLE, to = "Ana <ana@example.com>", subject = "Agenda (revised)", text = "Here is the revised agenda."}},
			},
			annotations = DESTRUCTIVE,
		}
		function mail.updateDraft(input: any): any
			return command("draft", compose("updateDraft", input, true))
		end

		help.functions.deleteDraft = {
			description = "Moves a draft to the trash folder. Returns {folder, ids?}. Fails without changes unless the message is flagged \\Draft or in the drafts folder." .. WRITE_NOTE,
			inputSchema = {
				type = "object",
				properties = {id = DRAFT_ID},
				required = {"id"},
				additionalProperties = false,
				examples = {{id = DRAFT_EXAMPLE}},
			},
			annotations = DESTRUCTIVE,
		}
		function mail.deleteDraft(input: any): any
			local args = options(input)
			local id = args.id
			args.id = nil
			assert(type(id) == "string" and id ~= "" and next(args) == nil, "deleteDraft takes one id and nothing else")
			return command("discard", {ids = {id}})
		end
	end

	if SENDS then
		help.functions.sendMessage = {
			description = "Sends a new message or reply through the configured SMTP server. Returns {sent=true, messageId, sentCopySaved, folder?, warnings?}. Uses the same composition fields as createDraft; 1 to 100 recipients across To/Cc/Bcc, at most 20 attachments and 6 MiB of attachment bytes, and 10 MiB for the complete MIME message. inReplyTo is an opaque mailbox message id and supplies the original subject, recipient and threading; replyAll also includes its other recipients. Bcc recipients are included in delivery but hidden in the message they receive. Sent copies follow the connection setting. sent=true confirms provider acceptance, not recipient delivery. Warnings report Sent-copy problems after acceptance: never resend to fix them. No automatic retries; after an interrupted send, check the provider before repeating it.",
			inputSchema = {type = "object", properties = composition(false), additionalProperties = false, examples = DRAFT_EXAMPLES},
			annotations = WRITE,
		}
		function mail.sendMessage(input: any): any
			return command("send", compose("sendMessage", input, false))
		end

		help.functions.sendDraft = {
			description = "Sends a saved draft, preserving its MIME attachments and threading. Returns {sent=true, messageId, sentCopySaved, draftRemoved, folder?, warnings?}. The draft must be flagged \\Draft or in the drafts folder, have exactly one From address" .. (if SHOWN then ", " .. SHOWN .. " (checked first, costing one more mailbox operation)," else "") .. " and 1 to 100 recipients, and be at most 10 MiB. Moves the draft to Trash only after SMTP acceptance. A warning or draftRemoved=false means the message was sent but mailbox cleanup failed: do not send that draft again. Interrupted sends are ambiguous and must not be automatically retried.",
			inputSchema = {
				type = "object",
				properties = {id = DRAFT_ID},
				required = {"id"},
				additionalProperties = false,
				examples = {{id = DRAFT_EXAMPLE}},
			},
			annotations = DESTRUCTIVE,
		}
		function mail.sendDraft(input: any): any
			local args = options(input)
			local id = args.id
			args.id = nil
			assert(type(id) == "string" and id ~= "" and next(args) == nil, "sendDraft takes one id and nothing else")
			if CONFIGURED ~= nil then
				-- An id names one immutable message, so the From read here is the From sent.
				sender("sendDraft", nil)
				local draft = command("fetch", {ids = {id}, maxBodyBytes = 0})[1]
				sender("sendDraft", if type(draft) == "table" and type(draft.from) == "string" then draft.from else "")
			end
			return command("sendDraft", {ids = {id}})
		end
	end

	return mail
end
-- End of the shared request layer.

-- Request layer shared verbatim by the CalDAV connectors; Hub runs each copy against every
-- consumer's fixtures.
type Options = {[string]: any}
type Element = {ns: string, name: string, attributes: {[string]: string}, children: {Element}, text: string}
type Response = {href: string, status: number?, props: {[string]: Element}}
-- line keeps a parsed content line verbatim, so writes reproduce every line they did not change.
type Prop = {name: string, params: {[string]: string}, value: string, line: string?, lists: {[string]: {string}}?}
type Component = {name: string, props: {Prop}, comps: {Component}}
type Zone = {name: string?, vtimezone: Component?}
type Time = {wall: number, date: boolean, utc: boolean, zone: Zone}
type Calendar = {[string]: any}
type Account = {home: string, addresses: {string}, calendars: {Calendar}, inbox: string?}
type Instance = {item: Options, start: number, finish: number}

local DAV = "DAV:"
local CALDAV = "urn:ietf:params:xml:ns:caldav"
local MAX_BODY = 2 * 1024 * 1024
local MAX_CALENDARS = 64
local MAX_DISCOVERED = 500
local MAX_INSTANCES = 1000
local MAX_CANDIDATES = 50000
local MAX_CHANGES = 500
local CONCURRENCY = 4
local DAY = 86400
local NONE: {any} = table.freeze({})

local function text(value: any, field: string): string
	assert(type(value) == "string" and value ~= "", field .. " must be a nonempty string")
	return value
end

local function options(value: any, name: string, allowed: {string}): Options
	if value == nil then return {} end
	assert(type(value) == "table", name .. " takes one options object")
	for key in value do
		assert(type(key) == "string" and table.find(allowed, key), name .. " received an unknown option " .. tostring(key))
	end
	return value
end

local function trim(value: string): string
	return (string.gsub(string.gsub(value, "^%s+", ""), "%s+$", ""))
end

local function upstream(operation: string, message: string, status: number?): never
	return houston.fail({operation = operation, layer = "upstream", upstream_status = status, retryable = false, message = message})
end

-- A JSON array, even when empty.
local function array(items: {any}): {any}
	local list = json.decode("[]")
	for _, item in items do table.insert(list, item) end
	return list
end

-- XML, as much as WebDAV multistatus replies need. Declarations such as DOCTYPE are refused, so only
-- the five predefined entities and character references are ever expanded.
local ENTITIES: {[string]: string} = {lt = "<", gt = ">", amp = "&", quot = "\"", apos = "'"}

local function unescapeXml(value: string): string
	return (string.gsub(value, "&(#?)(%w+);", (function(numeric: string, name: string): string
		if numeric == "" then
			local entity = ENTITIES[name]
			if entity == nil then error("unknown XML entity &" .. string.sub(name, 1, 40) .. ";") end
			return entity
		end
		local code = if string.sub(name, 1, 1) == "x" then tonumber(string.sub(name, 2), 16) else tonumber(name, 10)
		if code == nil or code < 1 or code > 0x10FFFF or (code >= 0xD800 and code <= 0xDFFF) then error("invalid XML character reference") end
		return utf8.char(code)
	end :: any)))
end

local function parseXml(source: string): Element
	local root: Element = {ns = "", name = "", attributes = {}, children = {}, text = ""}
	local stack: {Element} = {root}
	local qnames: {string} = {""}
	local scopes: {{[string]: string}} = {{xml = "http://www.w3.org/XML/1998/namespace"}}
	local texts: {{string}} = {{}}
	local position = 1
	while true do
		local open = string.find(source, "<", position, true)
		local chunk = string.sub(source, position, (open or #source + 1) - 1)
		if chunk ~= "" then table.insert(texts[#texts], unescapeXml(chunk)) end
		if open == nil then break end
		local head = string.sub(source, open, open + 8)
		if string.sub(head, 1, 4) == "<!--" then
			local close = string.find(source, "-->", open + 4, true)
			if close == nil then error("unterminated XML comment") end
			position = close + 3
		elseif head == "<![CDATA[" then
			local close = string.find(source, "]]>", open + 9, true)
			if close == nil then error("unterminated CDATA section") end
			table.insert(texts[#texts], string.sub(source, open + 9, close - 1))
			position = close + 3
		elseif string.sub(head, 1, 2) == "<?" then
			local close = string.find(source, "?>", open + 2, true)
			if close == nil then error("unterminated XML declaration") end
			position = close + 2
		elseif string.sub(head, 1, 2) == "<!" then
			error("XML declarations such as DOCTYPE are refused")
		elseif string.sub(head, 1, 2) == "</" then
			local qname, after = string.match(source, "^([^%s>]+)%s*>()", open + 2)
			if qname == nil or #stack == 1 or qname ~= qnames[#qnames] then error("mismatched XML closing tag") end
			local element = table.remove(stack) :: Element
			element.text = table.concat(table.remove(texts) :: {string})
			table.remove(qnames)
			table.remove(scopes)
			position = after :: number
		else
			local qname, at = string.match(source, "^([%w_:%.%-]+)()", open + 1)
			if qname == nil then error("invalid XML tag") end
			local scope = scopes[#scopes]
			local declared = false
			local empty = false
			local attributes: {[string]: string} = {}
			local cursor = at :: number
			while true do
				local p = string.match(source, "^%s*()", cursor) :: number
				if string.sub(source, p, p + 1) == "/>" then empty = true; cursor = p + 2; break end
				if string.sub(source, p, p) == ">" then cursor = p + 1; break end
				local name, quote, from = string.match(source, "^([%w_:%.%-]+)%s*=%s*(['\"])()", p)
				if name == nil then error("invalid XML attribute") end
				local close = string.find(source, quote :: string, from :: number, true)
				if close == nil then error("unterminated XML attribute") end
				local value = unescapeXml(string.sub(source, from :: number, close - 1))
				cursor = close + 1
				if name == "xmlns" or string.sub(name :: string, 1, 6) == "xmlns:" then
					if not declared then
						scope = table.clone(scope)
						declared = true
					end
					scope[if name == "xmlns" then "" else string.sub(name :: string, 7)] = value
				elseif not string.find(name :: string, ":", 1, true) then
					attributes[name :: string] = value
				end
			end
			local prefix, localName = string.match(qname :: string, "^([^:]*):(.+)$")
			if prefix == nil then prefix, localName = "", qname end
			local ns = scope[prefix :: string]
			if ns == nil then
				if prefix ~= "" then error("undeclared XML namespace prefix " .. (prefix :: string)) end
				ns = ""
			end
			local element: Element = {ns = ns, name = localName :: string, attributes = attributes, children = {}, text = ""}
			table.insert(stack[#stack].children, element)
			if not empty then
				table.insert(stack, element)
				table.insert(qnames, qname :: string)
				table.insert(scopes, scope)
				table.insert(texts, {})
			end
			position = cursor
		end
	end
	if #stack ~= 1 then error("unclosed XML element") end
	return root
end

local function children(element: Element?, ns: string, name: string): {Element}
	local found: {Element} = {}
	for _, item in (if element then element.children else NONE) :: {Element} do
		if item.ns == ns and item.name == name then table.insert(found, item) end
	end
	return found
end

local function child(element: Element?, ns: string, name: string): Element?
	return children(element, ns, name)[1]
end

local function escapeXml(value: string): string
	return (string.gsub(value, "[<>&\"']", {["<"] = "&lt;", [">"] = "&gt;", ["&"] = "&amp;", ["\""] = "&quot;", ["'"] = "&apos;"}))
end

local function statusOf(element: Element?): number?
	if element == nil then return nil end
	return tonumber(string.match(element.text, "HTTP/%d[%.%d]*%s+(%d%d%d)"))
end

-- The D:response entries of a multistatus, each with the properties found (200) by local name.
local function multistatus(root: Element): (Element, {Response})
	local top = child(root, DAV, "multistatus")
	if top == nil then error("the reply is not a WebDAV multistatus") end
	local found: {Response} = {}
	for _, response in children(top, DAV, "response") do
		local href = child(response, DAV, "href")
		if href ~= nil then
			local props: {[string]: Element} = {}
			for _, propstat in children(response, DAV, "propstat") do
				local status = statusOf(child(propstat, DAV, "status"))
				local prop = child(propstat, DAV, "prop")
				if prop ~= nil and (status == nil or status == 200) then
					for _, value in prop.children do props[value.name] = value end
				end
			end
			table.insert(found, {href = trim(href.text), status = statusOf(child(response, DAV, "status")), props = props})
		end
	end
	return top :: Element, found
end

local function hrefs(element: Element?): {string}
	local found: {string} = {}
	for _, href in children(element, DAV, "href") do table.insert(found, trim(href.text)) end
	return found
end

-- Addresses. Every href the server returns or a caller passes resolves to an https URL on a host
-- this connection may reach, without query, fragment or the default port.
local function split(address: string): (string, string)
	local host, path = string.match(address, "^[hH][tT][tT][pP][sS]://([^/?#]+)(/[^?#]*)$")
	if host == nil then error("not an https URL") end
	local lowered = string.lower(host :: string)
	if string.sub(lowered, -4) == ":443" then lowered = string.sub(lowered, 1, -5) end
	return lowered, path :: string
end

local function absolute(operation: string, href: string, base: string): string
	local value = trim(href)
	local baseHost, basePath = split(base)
	local host, path = baseHost, value
	if string.match(value, "^%a[%w+.-]*:") then
		local ok, h, p = pcall(split, value)
		if not ok then upstream(operation, SERVICE .. " returned an address that is not https: " .. string.sub(value, 1, 200)) end
		host, path = h, p
	elseif string.sub(value, 1, 1) ~= "/" then
		path = (string.match(basePath, "^(.*/)") or "/") .. value
	end
	if path == "" or string.find(path, "[?#%s]") then upstream(operation, SERVICE .. " returned an invalid address: " .. string.sub(value, 1, 200)) end
	local target = reach(host, baseHost)
	if target == nil then upstream(operation, SERVICE .. " pointed to " .. string.sub(host, 1, 100) .. ", which this connection may not reach") end
	return "https://" .. (target :: string) .. path
end

-- Requests. Replies are read with a 2 MiB limit and parsed one at a time. Luau has no clock, so the
-- last reply's Date header (RFC 9110 §6.6.1) stands for now in DTSTAMP and LAST-MODIFIED.
local serverDate: string? = nil

local function read(operation: string, response: HttpResponse): string
	local date = response.headers.date
	if date and date[1] then serverDate = date[1] end
	local ok, body = pcall(function() return await(response.body:readAll(MAX_BODY)) end)
	if not ok then
		if not string.find(tostring(body), "limit_exceeded", 1, true) then error(body, 0) end
		upstream(operation, SERVICE .. " sent a reply over 2 MiB: narrow the time range or name one calendar", response.statusCode)
	end
	return body :: string
end

local function header(response: HttpResponse, name: string): string?
	local values = response.headers[name]
	return if values then values[1] else nil
end

-- WebDAV refusals carry a DAV:error element naming the failed precondition (RFC 4918 §16, RFC 4791 §1.3).
local function condition(body: string): string?
	local ok, root = pcall(parseXml, body)
	if not ok then return nil end
	local problem = child(root :: Element, DAV, "error")
	return if problem and problem.children[1] then problem.children[1].name else nil
end

-- Only 401 means a refused password, except a 403 on the first discovery request, which iCloud
-- sends for a wrong one. A write that failed with a server error may still have been applied, so
-- only a refused (429) write is retryable.
-- body is the reply's start when the caller already read it.
local function fail(operation: string, response: HttpResponse, write: boolean, signIn: boolean?, body: string?): never
	local status = response.statusCode
	if body == nil then body = await(response.body:readPrefix(4096)) end
	local text = body :: string
	local precondition = condition(text)
	local message = SERVICE .. " HTTP " .. tostring(status) .. (if precondition then " (" .. precondition .. ")" else "")
	if status == 401 or (status == 403 and signIn) then
		message ..= ": it refused the username or password. " .. SIGN_IN
	elseif precondition == "need-privileges" then
		message ..= ": this account may not do that; the calendar may be read-only"
	elseif status == 404 then
		message ..= ": not found; list calendars or events again"
	elseif status == 412 then
		message ..= ": it changed since it was read, or already exists; read it again"
	elseif precondition == nil then
		local detail = trim((string.gsub(string.gsub(string.sub(text, 1, 600), "<[^>]*>", " "), "%s+", " ")))
		if detail ~= "" then message ..= ": " .. detail end
	end
	local retry = header(response, "retry-after")
	if retry then message ..= "; Retry-After: " .. string.sub(retry, 1, 40) end
	return houston.fail({operation = operation, layer = "upstream", upstream_status = status, message = message,
		retryable = status == 429 or (not write and (status == 500 or status == 502 or status == 503 or status == 504))})
end

local function dav(method: string, href: string, depth: string, body: string): any
	return http.request({method = method, url = href, body = body,
		headers = {["Content-Type"] = {"application/xml; charset=utf-8"}, Depth = {depth}}})
end

local function davReply(operation: string, response: HttpResponse): (Element, {Response})
	if response.statusCode ~= 207 then fail(operation, response, false) end
	local body = read(operation, response)
	local ok, top, found = pcall(function() return multistatus(parseXml(body)) end)
	if not ok then upstream(operation, SERVICE .. " returned invalid XML: " .. tostring(top), 207) end
	return top :: Element, found :: {Response}
end

-- Starts at most CONCURRENCY requests at a time, then hands each reply to handle in order.
local function batched(items: {any}, start: (any) -> any, handle: (any, HttpResponse) -> ())
	for first = 1, #items, CONCURRENCY do
		local operations = {}
		for index = first, math.min(first + CONCURRENCY - 1, #items) do table.insert(operations, start(items[index])) end
		local replies = awaitAll(operations)
		for offset = 1, replies.n do handle(items[first + offset - 1], replies[offset]) end
	end
end

-- iCalendar (RFC 5545 §3.1): unfolded content lines, parameters and nested components.
local function unescapeText(value: string): string
	return (string.gsub(value, "\\(.)", function(c: string): string
		return if c == "n" or c == "N" then "\n" else c
	end))
end

local function contentLine(line: string): Prop
	local name, rest = string.match(line, "^([%w%-]+)(.*)$")
	if name == nil then error("invalid iCalendar line") end
	local params: {[string]: string} = {}
	local cursor = 1
	local tail = rest :: string
	-- Parameters with several values, such as MEMBER="a","b", keep the list for writing them back.
	local lists: {[string]: {string}} = {}
	while string.sub(tail, cursor, cursor) == ";" do
		local key, after = string.match(tail, "^([%w%-]+)=()", cursor + 1)
		if key == nil then error("invalid iCalendar parameter") end
		local values: {string} = {}
		cursor = after :: number
		repeat
			if string.sub(tail, cursor, cursor) == "\"" then
				local close = string.find(tail, "\"", cursor + 1, true)
				if close == nil then error("unterminated iCalendar parameter") end
				table.insert(values, string.sub(tail, cursor + 1, close - 1))
				cursor = close + 1
			else
				local value, next = string.match(tail, "^([^;:,\"]*)()", cursor)
				table.insert(values, value :: string)
				cursor = next :: number
			end
			local more = string.sub(tail, cursor, cursor) == ","
			if more then cursor += 1 end
		until not more
		params[string.lower(key :: string)] = table.concat(values, ",")
		if #values > 1 then lists[string.lower(key :: string)] = values end
	end
	if string.sub(tail, cursor, cursor) ~= ":" then error("invalid iCalendar line") end
	return {name = string.upper(name :: string), params = params, value = string.sub(tail, cursor + 1), line = line, lists = if next(lists) then lists else nil}
end

local function parseIcal(source: string): Component
	local root: Component = {name = "", props = {}, comps = {}}
	local stack: {Component} = {root}
	local unfolded = string.gsub(string.gsub(source, "\r\n", "\n"), "\n[ \t]", "")
	for line in string.gmatch(unfolded .. "\n", "([^\n]*)\n") do
		line = string.gsub(line, "\r$", "")
		if line ~= "" then
			local prop = contentLine(line)
			if prop.name == "BEGIN" then
				local comp: Component = {name = string.upper(prop.value), props = {}, comps = {}}
				table.insert(stack[#stack].comps, comp)
				table.insert(stack, comp)
			elseif prop.name == "END" then
				if #stack == 1 or stack[#stack].name ~= string.upper(prop.value) then error("mismatched iCalendar END") end
				table.remove(stack)
			else
				if #stack == 1 then error("iCalendar property outside a component") end
				table.insert(stack[#stack].props, prop)
			end
		end
	end
	if #stack ~= 1 or root.comps[1] == nil or root.comps[1].name ~= "VCALENDAR" then error("not an iCalendar object") end
	return root
end

local function prop(comp: Component, name: string): Prop?
	for _, item in comp.props do if item.name == name then return item end end
	return nil
end

-- A calendar object's VTIMEZONEs by TZID.
local function tzTable(calendar: Component): {[string]: Component}
	local found: {[string]: Component} = {}
	for _, comp in calendar.comps do
		local tzid = if comp.name == "VTIMEZONE" then prop(comp, "TZID") else nil
		if tzid then found[(tzid :: Prop).value] = comp end
	end
	return found
end

-- Civil time without a time zone: days since 1970-01-01 and seconds since its midnight.
local function daysFromCivil(year: number, month: number, day: number): number
	local y = if month <= 2 then year - 1 else year
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local doy = math.floor((153 * (if month > 2 then month - 3 else month + 9) + 2) / 5) + day - 1
	local doe = yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy
	return era * 146097 + doe - 719468
end

local function civilFromDays(days: number): (number, number, number)
	local z = days + 719468
	local era = math.floor(z / 146097)
	local doe = z - era * 146097
	local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
	local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
	local mp = math.floor((5 * doy + 2) / 153)
	local day = doy - math.floor((153 * mp + 2) / 5) + 1
	local month = if mp < 10 then mp + 3 else mp - 9
	return yoe + era * 400 + (if month <= 2 then 1 else 0), month, day
end

local function daysInMonth(year: number, month: number): number
	return daysFromCivil(if month == 12 then year + 1 else year, if month == 12 then 1 else month + 1, 1) - daysFromCivil(year, month, 1)
end

-- 0 is Monday.
local function weekday(days: number): number
	return (days + 3) % 7
end

local function isoWall(wall: number): string
	local days = math.floor(wall / DAY)
	local seconds = wall - days * DAY
	local y, m, d = civilFromDays(days)
	return string.format("%04d-%02d-%02dT%02d:%02d:%02d", y, m, d, seconds // 3600, seconds // 60 % 60, seconds % 60)
end

local function isoDate(days: number): string
	local y, m, d = civilFromDays(days)
	return string.format("%04d-%02d-%02d", y, m, d)
end

-- iCalendar's compact form: 20261207 for a date, 20261207T090000 for a date and time.
local function compact(wall: number, date: boolean): string
	return if date then (string.gsub(isoDate(math.floor(wall / DAY)), "-", "")) else (string.gsub(isoWall(wall), "[-:]", ""))
end

-- Parses ISO 8601 (2026-12-07T09:00:00, with Z or an offset) or iCalendar (20261207T090000Z) date-times
-- and dates. Returns wall seconds, whether it is a date, and the offset in seconds when one is given.
local function parseWhen(value: string): (number?, boolean, number?)
	local y, m, d, rest = string.match(value, "^(%d%d%d%d)%-?(%d%d)%-?(%d%d)(.*)$")
	if y == nil then return nil, false, nil end
	local year, month, day = tonumber(y) :: number, tonumber(m) :: number, tonumber(d) :: number
	if month < 1 or month > 12 or day < 1 or day > daysInMonth(year, month) then return nil, false, nil end
	local days = daysFromCivil(year, month, day)
	if rest == "" then return days * DAY, true, nil end
	local h, mi, s, zone = string.match(rest :: string, "^T(%d%d):?(%d%d):?(%d%d)(.*)$")
	if h == nil then return nil, false, nil end
	local hour, minute, second = tonumber(h) :: number, tonumber(mi) :: number, tonumber(s) :: number
	if hour > 23 or minute > 59 or second > 60 then return nil, false, nil end
	local wall = days * DAY + hour * 3600 + minute * 60 + math.min(second, 59)
	if zone == "" then return wall, false, nil end
	if zone == "Z" then return wall, false, 0 end
	local sign, oh, om = string.match(zone :: string, "^([+-])(%d%d):?(%d%d)$")
	if sign == nil then return nil, false, nil end
	local offset = (tonumber(oh) :: number) * 3600 + (tonumber(om) :: number) * 60
	return wall, false, if sign == "-" then -offset else offset
end

-- Time zones: IANA names through the runtime's tz database; other TZIDs, such as Outlook's Windows
-- names, through the object's own VTIMEZONE; floating times in the default zone.
local zoneCache: {[string]: boolean} = {}

local function known(name: string): boolean
	if zoneCache[name] == nil then zoneCache[name] = (pcall(tz.toUtc, name, "2000-01-01T00:00:00")) end
	return zoneCache[name]
end

-- /mozilla.org/20050126_1/Europe/Paris and similar prefixed TZIDs end with the IANA name.
local function ianaName(tzid: string): string?
	if known(tzid) then return tzid end
	local parts = string.split(tzid, "/")
	for count = 2, 3 do
		if #parts > count then
			local name = table.concat(parts, "/", #parts - count + 1)
			if known(name) then return name end
		end
	end
	return nil
end

local function offsetSeconds(value: string): number
	local sign, h, m, s = string.match(value, "^([+-])(%d%d)(%d%d)(%d*)$")
	if sign == nil then error("invalid UTC offset " .. value) end
	local seconds = (tonumber(h) :: number) * 3600 + (tonumber(m) :: number) * 60 + (tonumber(s) or 0)
	return if sign == "-" then -seconds else seconds
end

local expandRule: (string, number, number, number, number, ((number) -> number)?) -> {number}

-- A VTIMEZONE's onsets as {wall, offset}: those without a rule once, rule onsets per year, both
-- cached, so a recurring event in such a zone expands each observance once per year it touches.
type Onsets = {fixed: {{number}}, years: {[number]: {{number}}}}
local onsetCache: {[Component]: Onsets} = {}

local function onsets(vtimezone: Component, year: number): (Onsets, {{number}})
	local entry = onsetCache[vtimezone]
	if entry == nil then
		local fixed: {{number}} = {}
		for _, observance in vtimezone.comps do
			local start, to = prop(observance, "DTSTART"), prop(observance, "TZOFFSETTO")
			local first = if start then parseWhen((start :: Prop).value) else nil
			if first and to then
				local offset = offsetSeconds((to :: Prop).value)
				if prop(observance, "RRULE") == nil then table.insert(fixed, {first :: number, offset}) end
				for _, rdate in observance.props do
					if rdate.name == "RDATE" then
						for _, item in string.split(rdate.value, ",") do
							local at = parseWhen(item)
							if at then table.insert(fixed, {at :: number, offset}) end
						end
					end
				end
			end
		end
		entry = {fixed = fixed, years = {}}
		onsetCache[vtimezone] = entry :: Onsets
	end
	local cached = (entry :: Onsets).years[year]
	if cached == nil then
		local found: {{number}} = {}
		local from, to = daysFromCivil(year, 1, 1) * DAY, daysFromCivil(year + 1, 1, 1) * DAY
		for _, observance in vtimezone.comps do
			local start, offsetTo, rule = prop(observance, "DTSTART"), prop(observance, "TZOFFSETTO"), prop(observance, "RRULE")
			local first = if start then parseWhen((start :: Prop).value) else nil
			if first and offsetTo and rule and (first :: number) < to then
				local offset = offsetSeconds((offsetTo :: Prop).value)
				for _, at in expandRule((rule :: Prop).value, first :: number, from, to, 24) do table.insert(found, {at, offset}) end
			end
		end
		(entry :: Onsets).years[year] = found
		cached = found
	end
	return entry :: Onsets, cached :: {{number}}
end

-- The UTC offset a VTIMEZONE gives a wall time: that of the latest observance onset at or before it.
local function vtimezoneOffset(vtimezone: Component, wall: number): number
	local year = civilFromDays(math.floor(wall / DAY))
	local entry, current = onsets(vtimezone, year)
	local _, previous = onsets(vtimezone, year - 1)
	local best, offset = -math.huge, nil
	for _, list in {entry.fixed, current, previous} do
		for _, onset in list do
			if onset[1] <= wall and onset[1] > best then best, offset = onset[1], onset[2] end
		end
	end
	if offset == nil then
		for _, onset in entry.fixed do if offset == nil or onset[1] < best then best, offset = onset[1], onset[2] end end
	end
	return offset or 0
end

local function toUtc(wall: number, zone: Zone): number
	if zone.name then
		local instant = parseWhen(tz.toUtc(zone.name :: string, isoWall(wall)))
		return instant :: number
	elseif zone.vtimezone then
		return wall - vtimezoneOffset(zone.vtimezone :: Component, wall)
	end
	return wall
end

local function fromUtc(instant: number, zone: Zone): number
	if zone.name then
		local local_ = parseWhen(string.sub(tz.toLocal(zone.name :: string, isoWall(instant) .. "Z"), 1, 19))
		return local_ :: number
	elseif zone.vtimezone then
		local guess = instant + vtimezoneOffset(zone.vtimezone :: Component, instant)
		return instant + vtimezoneOffset(zone.vtimezone :: Component, guess)
	end
	return instant
end

local UTC: Zone = {name = "UTC"}

local function zoneOf(tzid: string?, timezones: {[string]: Component}, default: Zone): Zone
	if tzid == nil then return default end
	local name = ianaName(tzid :: string)
	if name then return {name = name} end
	if timezones[tzid :: string] then return {vtimezone = timezones[tzid :: string]} end
	return default
end

local function timeOf(p: Prop, timezones: {[string]: Component}, default: Zone): Time?
	local wall, date, offset = parseWhen(p.value)
	if wall == nil then return nil end
	if offset ~= nil then return {wall = (wall :: number) - offset, date = false, utc = true, zone = UTC} end
	return {wall = wall :: number, date = date, utc = false, zone = if date then default else zoneOf(p.params.tzid, timezones, default)}
end

local function instantOf(t: Time): number
	return if t.utc then t.wall else toUtc(t.wall, t.zone)
end

-- DURATION values (RFC 5545 §3.3.6): days and weeks are nominal, hours to seconds exact.
local function duration(value: string): (number, number)
	local sign, body = string.match(value, "^([+-]?)P(.+)$")
	if sign == nil then error("invalid DURATION " .. string.sub(value, 1, 40)) end
	local days, seconds = 0, 0
	local weeks = string.match(body :: string, "^(%d+)W$")
	if weeks then
		days = 7 * (tonumber(weeks) :: number)
	else
		local d, t = string.match(body :: string, "^(%d*)D?(.*)$")
		days = tonumber(d) or 0
		if t ~= "" then
			-- Each of hours, minutes and seconds is optional but keeps its order: PT30M, PT1H, PT1H30M.
			local h, m, sec = string.match(t :: string, "^T(%d*%a?)(%d*%a?)(%d*%a?)$")
			if h == nil then error("invalid DURATION " .. string.sub(value, 1, 40)) end
			local units: {[string]: number} = {}
			local order = 0
			for _, part in {h :: string, m :: string, sec :: string} do
				if part ~= "" then
					local amount, unit = string.match(part, "^(%d+)([HMS])$")
					local rank = if unit == "H" then 1 elseif unit == "M" then 2 elseif unit == "S" then 3 else nil
					if amount == nil or rank == nil or rank <= order then error("invalid DURATION " .. string.sub(value, 1, 40)) end
					order = rank
					units[unit :: string] = tonumber(amount) :: number
				end
			end
			seconds = (units.H or 0) * 3600 + (units.M or 0) * 60 + (units.S or 0)
		end
	end
	return if sign == "-" then -days else days, if sign == "-" then -seconds else seconds
end

-- Recurrence rules (RFC 5545 §3.3.10), expanded in wall time.
local WEEKDAYS: {[string]: number} = {MO = 0, TU = 1, WE = 2, TH = 3, FR = 4, SA = 5, SU = 6}
local UNITS: {[string]: number} = {SECONDLY = 1, MINUTELY = 60, HOURLY = 3600}
type Rule = {
	freq: string, interval: number, count: number?, untilWall: number?, untilDate: boolean, untilUtc: boolean,
	bymonth: {number}?, byweekno: {number}?, byyearday: {number}?, bymonthday: {number}?,
	byday: {{n: number, wd: number}}?, byhour: {number}?, byminute: {number}?, bysecond: {number}?,
	bysetpos: {number}?, wkst: number,
}

local function numbers(value: string, low: number, high: number): {number}
	local found: {number} = {}
	for _, item in string.split(value, ",") do
		local n = tonumber(item)
		if n == nil or n ~= math.floor(n) or math.abs(n) < low or math.abs(n) > high then error("invalid RRULE value " .. item) end
		table.insert(found, n :: number)
	end
	return found
end

local function parseRule(value: string): Rule
	local rule: Rule = {freq = "", interval = 1, untilDate = false, untilUtc = false, wkst = 0}
	for _, part in string.split(value, ";") do
		local key, item = string.match(part, "^([%w]+)=(.+)$")
		if key == nil then error("invalid RRULE part " .. part) end
		key = string.upper(key :: string)
		local v = string.upper(item :: string)
		if key == "FREQ" then
			if not (UNITS[v] or v == "DAILY" or v == "WEEKLY" or v == "MONTHLY" or v == "YEARLY") then error("unsupported FREQ " .. v) end
			rule.freq = v
		elseif key == "INTERVAL" then rule.interval = numbers(v, 1, 100000)[1]
		elseif key == "COUNT" then rule.count = numbers(v, 1, 1000000)[1]
		elseif key == "UNTIL" then
			local wall, date, offset = parseWhen(v)
			if wall == nil then error("invalid UNTIL " .. v) end
			rule.untilWall, rule.untilDate, rule.untilUtc = wall, date, offset ~= nil
		elseif key == "BYMONTH" then rule.bymonth = numbers(v, 1, 12)
		elseif key == "BYWEEKNO" then rule.byweekno = numbers(v, 1, 53)
		elseif key == "BYYEARDAY" then rule.byyearday = numbers(v, 1, 366)
		elseif key == "BYMONTHDAY" then rule.bymonthday = numbers(v, 1, 31)
		elseif key == "BYHOUR" then rule.byhour = numbers(v, 0, 23)
		elseif key == "BYMINUTE" then rule.byminute = numbers(v, 0, 59)
		elseif key == "BYSECOND" then rule.bysecond = numbers(v, 0, 60)
		elseif key == "BYSETPOS" then rule.bysetpos = numbers(v, 1, 366)
		elseif key == "WKST" then
			rule.wkst = WEEKDAYS[v] or error("invalid WKST " .. v)
		elseif key == "BYDAY" then
			local days: {{n: number, wd: number}} = {}
			for _, entry in string.split(v, ",") do
				local n, wd = string.match(entry, "^([+-]?%d*)(%a%a)$")
				if n == nil or WEEKDAYS[wd :: string] == nil then error("invalid BYDAY " .. entry) end
				local ordinal = tonumber(n) or 0
				if math.abs(ordinal) > 53 then error("invalid BYDAY " .. entry) end
				table.insert(days, {n = ordinal, wd = WEEKDAYS[wd :: string]})
			end
			rule.byday = days
		elseif key ~= "RSCALE" and key ~= "SKIP" then
			error("unsupported RRULE part " .. key)
		end
	end
	if rule.freq == "" then error("RRULE has no FREQ") end
	if rule.count and rule.untilWall then error("RRULE has both COUNT and UNTIL") end
	return rule
end

local function has(list: {number}?, value: number, size: number): boolean
	if list == nil then return true end
	for _, item in list :: {number} do
		if item == value or (item < 0 and size + item + 1 == value) then return true end
	end
	return false
end

-- Week number of a day under WKST (week 1 has at least four days of the year) and the year's weeks.
local function weekNumber(days: number, wkst: number): (number, number)
	local y = civilFromDays(days)
	local function weekOne(year: number): number
		local jan4 = daysFromCivil(year, 1, 4)
		return jan4 - (weekday(jan4) - wkst) % 7
	end
	local start = weekOne(y)
	if days < start then
		start = weekOne(y - 1)
	elseif days >= weekOne(y + 1) then
		start = weekOne(y + 1)
	end
	local weekYear = civilFromDays(start + 3)
	return math.floor((days - start) / 7) + 1, math.floor((weekOne(weekYear + 1) - weekOne(weekYear)) / 7)
end

local function dayMatches(rule: Rule, days: number, monthScope: boolean): boolean
	local y, m, d = civilFromDays(days)
	if not has(rule.bymonth, m, 12) then return false end
	local dim = daysInMonth(y, m)
	if not has(rule.bymonthday, d, dim) then return false end
	if rule.byyearday then
		local doy = days - daysFromCivil(y, 1, 1) + 1
		if not has(rule.byyearday, doy, daysFromCivil(y + 1, 1, 1) - daysFromCivil(y, 1, 1)) then return false end
	end
	if rule.byweekno then
		local week, weeks = weekNumber(days, rule.wkst)
		if not has(rule.byweekno, week, weeks) then return false end
	end
	if rule.byday then
		local wd = weekday(days)
		local matched = false
		for _, entry in rule.byday :: {{n: number, wd: number}} do
			if entry.wd == wd then
				if entry.n == 0 or rule.freq == "WEEKLY" or rule.freq == "DAILY" or UNITS[rule.freq] then
					matched = true
				elseif monthScope then
					matched = matched or entry.n == math.floor((d - 1) / 7) + 1 or entry.n == -(math.floor((dim - d) / 7) + 1)
				else
					local doy = days - daysFromCivil(y, 1, 1)
					local diy = daysFromCivil(y + 1, 1, 1) - daysFromCivil(y, 1, 1)
					matched = matched or entry.n == math.floor(doy / 7) + 1 or entry.n == -(math.floor((diy - 1 - doy) / 7) + 1)
				end
			end
		end
		if not matched then return false end
	end
	return true
end

local function times(rule: Rule, day: number, h0: number, mi0: number, s0: number, out: {number})
	local hours: {number} = rule.byhour or {h0}
	local minutes: {number} = rule.byminute or {mi0}
	local seconds: {number} = rule.bysecond or {s0}
	for _, hour in hours do
		for _, minute in minutes do
			for _, second in seconds do
				table.insert(out, day * DAY + hour * 3600 + minute * 60 + math.min(second, 59))
			end
		end
	end
end

-- Occurrence wall times of rule from start that may fall in [from, to), at most limit of them.
-- Without COUNT, periods before from are skipped.
expandRule = function(value: string, start: number, from: number, to: number, limit: number, utcOf: ((number) -> number)?): {number}
	local rule = parseRule(value)
	local budget = MAX_CANDIDATES
	local d0 = math.floor(start / DAY)
	local t0 = start - d0 * DAY
	local h0, mi0, s0 = t0 // 3600, t0 // 60 % 60, t0 % 60
	local y0, m0, md0 = civilFromDays(d0)
	if rule.freq == "YEARLY" and not (rule.bymonthday or rule.byday or rule.byyearday or rule.byweekno) then
		rule.bymonthday = {md0}
		if rule.bymonth == nil then rule.bymonth = {m0} end
	elseif rule.freq == "YEARLY" and rule.byweekno and not (rule.byday or rule.bymonthday or rule.byyearday) then
		rule.byday = {{n = 0, wd = weekday(d0)}}
	elseif rule.freq == "MONTHLY" and not (rule.bymonthday or rule.byday) then
		rule.bymonthday = {md0}
	elseif rule.freq == "WEEKLY" and not rule.byday then
		rule.byday = {{n = 0, wd = weekday(d0)}}
	end
	local unit = UNITS[rule.freq]
	local weekStart = d0 - (weekday(d0) - rule.wkst) % 7
	local first = 0
	if rule.count == nil and from > start then
		local gap = from - start
		if rule.freq == "YEARLY" then
			first = math.floor((civilFromDays(math.floor(from / DAY)) - y0) / rule.interval) - 1
		elseif rule.freq == "MONTHLY" then
			local y, m = civilFromDays(math.floor(from / DAY))
			first = math.floor(((y - y0) * 12 + m - m0) / rule.interval) - 1
		elseif rule.freq == "WEEKLY" then
			first = math.floor(gap / (7 * DAY * rule.interval)) - 1
		elseif rule.freq == "DAILY" then
			first = math.floor(gap / (DAY * rule.interval)) - 1
		else
			first = math.floor(gap / (unit * rule.interval)) - 1
		end
		first = math.max(first, 0)
	end
	-- RFC 5545 §3.3.10: DTSTART is always the first occurrence and counts toward COUNT, even when
	-- the rule would not produce it.
	local found: {number} = {}
	local count = 1
	if start >= from and start < to then table.insert(found, start) end
	local k = first
	while true do
		local candidates: {number} = {}
		local periodStart: number
		if rule.freq == "YEARLY" then
			local year = y0 + k * rule.interval
			if year > 9999 then break end
			periodStart = daysFromCivil(year, 1, 1) * DAY
			local monthScope = rule.bymonth ~= nil and rule.byweekno == nil
			-- Only the months a rule names need walking, unless week or year days select the dates.
			local months: {number} = if rule.bymonth and not rule.byweekno and not rule.byyearday then rule.bymonth :: {number} else {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12}
			for _, month in months do
				local firstDay = daysFromCivil(year, month, 1)
				for day = firstDay, firstDay + daysInMonth(year, month) - 1 do
					budget -= 1
					if dayMatches(rule, day, monthScope) then times(rule, day, h0, mi0, s0, candidates) end
				end
			end
		elseif rule.freq == "MONTHLY" then
			local index = (y0 * 12 + m0 - 1) + k * rule.interval
			local year, month = index // 12, index % 12 + 1
			if year > 9999 then break end
			local firstDay = daysFromCivil(year, month, 1)
			periodStart = firstDay * DAY
			for day = firstDay, firstDay + daysInMonth(year, month) - 1 do
				budget -= 1
				if dayMatches(rule, day, true) then times(rule, day, h0, mi0, s0, candidates) end
			end
		elseif rule.freq == "WEEKLY" then
			local firstDay = weekStart + 7 * k * rule.interval
			periodStart = firstDay * DAY
			for day = firstDay, firstDay + 6 do
				budget -= 1
				if dayMatches(rule, day, true) then times(rule, day, h0, mi0, s0, candidates) end
			end
		elseif rule.freq == "DAILY" then
			local day = d0 + k * rule.interval
			periodStart = day * DAY
			budget -= 1
			if dayMatches(rule, day, true) then times(rule, day, h0, mi0, s0, candidates) end
		else
			periodStart = (start - start % unit) + k * rule.interval * unit
			local day = math.floor(periodStart / DAY)
			local within = periodStart - day * DAY
			local hour, minute, second = within // 3600, within // 60 % 60, within % 60
			budget -= 1
			if dayMatches(rule, day, true) and has(rule.byhour, hour, 24) and (unit == 3600 or has(rule.byminute, minute, 60)) and (unit ~= 1 or has(rule.bysecond, second, 61)) then
				for _, m in (if unit == 3600 then rule.byminute or {mi0} else {minute}) :: {number} do
					for _, s in (if unit <= 60 and unit ~= 1 then rule.bysecond or {s0} elseif unit == 1 then {second} else rule.bysecond or {s0}) :: {number} do
						table.insert(candidates, day * DAY + hour * 3600 + m * 60 + math.min(s, 59))
					end
				end
			end
		end
		budget -= #candidates
		if budget < 0 then error("candidate limit") end
		table.sort(candidates)
		if rule.bysetpos then
			local picked: {number} = {}
			for _, pos in rule.bysetpos :: {number} do
				local index = if pos > 0 then pos else #candidates + pos + 1
				if candidates[index] and not table.find(picked, candidates[index]) then table.insert(picked, candidates[index]) end
			end
			table.sort(picked)
			candidates = picked
		end
		for _, candidate in candidates do
			if candidate > start then
				if rule.untilWall then
					local untilWall = rule.untilWall :: number
					if rule.untilDate then
						if math.floor(candidate / DAY) > math.floor(untilWall / DAY) then return found end
					elseif (if rule.untilUtc and utcOf then utcOf(candidate) else candidate) > untilWall then
						return found
					end
				end
				count += 1
				if rule.count and count > rule.count then return found end
				if candidate < to then
					if candidate >= from then table.insert(found, candidate) end
				elseif rule.count == nil then
					return found
				end
				if #found >= limit then return found end
			end
		end
		if periodStart >= to then break end
		k += 1
	end
	return found
end

-- iCalendar values as JSON: lowercase names, dates in ISO form, parameters beside the value.
local REPEATED: {[string]: boolean} = {ATTENDEE = true, ATTACH = true, CATEGORIES = true, COMMENT = true, CONTACT = true,
	EXDATE = true, RDATE = true, ["RELATED-TO"] = true, RESOURCES = true, ["REQUEST-STATUS"] = true}
local LISTS: {[string]: boolean} = {CATEGORIES = true, RESOURCES = true, EXDATE = true, RDATE = true}
local DATES: {[string]: boolean} = {DTSTART = true, DTEND = true, DUE = true, ["RECURRENCE-ID"] = true, EXDATE = true,
	RDATE = true, DTSTAMP = true, CREATED = true, ["LAST-MODIFIED"] = true, COMPLETED = true}
local RAW: {[string]: boolean} = {RRULE = true, EXRULE = true, ATTENDEE = true, ORGANIZER = true, URL = true, GEO = true,
	CONFERENCE = true, IMAGE = true, TZURL = true, SOURCE = true,
	TRIGGER = true, DURATION = true, ATTACH = true, TZOFFSETFROM = true, TZOFFSETTO = true}

local function isoValue(value: string): string
	local start, finish = string.match(value, "^([^/]+)/(.+)$")
	if start then return isoValue(start :: string) .. "/" .. isoValue(finish :: string) end
	local wall, date, offset = parseWhen(value)
	if wall == nil then return value end
	if date then return isoDate(math.floor((wall :: number) / DAY)) end
	return isoWall(wall :: number) .. (if offset == 0 then "Z" elseif offset then string.sub(value, -6) else "")
end

local function values(p: Prop): {string}
	if not LISTS[p.name] then return {p.value} end
	local found: {string} = {}
	local current: {string} = {}
	local escaped = false
	for _, c in string.split(p.value, "") do
		if escaped then table.insert(current, "\\" .. c); escaped = false
		elseif c == "\\" then escaped = true
		elseif c == "," then table.insert(found, table.concat(current)); current = {}
		else table.insert(current, c) end
	end
	table.insert(found, table.concat(current))
	return found
end

local function propValue(p: Prop, raw: string): any
	local value = if DATES[p.name] then isoValue(raw) elseif RAW[p.name] then raw else unescapeText(raw)
	if next(p.params) == nil then return value end
	local item: Options = {value = value}
	local extra = false
	for key, param in p.params do
		if key ~= "value" then item[key] = param; extra = true end
	end
	return if extra then item else value
end

local function toJson(comp: Component): Options
	local object: Options = {}
	for _, p in comp.props do
		local key = string.lower(p.name)
		for _, raw in values(p) do
			local value = propValue(p, raw)
			if REPEATED[p.name] then
				if object[key] == nil then object[key] = {} end
				table.insert(object[key], value)
			elseif object[key] == nil then
				object[key] = value
			else
				if type(object[key]) ~= "table" or object[key].value ~= nil or object[key][1] == nil then object[key] = {object[key]} end
				table.insert(object[key], value)
			end
		end
	end
	for _, sub in comp.comps do
		local key = string.lower(sub.name)
		if object[key] == nil then object[key] = {} end
		table.insert(object[key], toJson(sub))
	end
	return object
end

-- A calendar object resource: one UID's master VEVENT, its overrides, and the VTIMEZONEs they use.
type Resource = {master: Component?, overrides: {Component}, timezones: {[string]: Component}}

local function resource(operation: string, data: string, status: number?): Resource
	local ok, parsed = pcall(parseIcal, data)
	if not ok then upstream(operation, SERVICE .. " returned invalid iCalendar data: " .. tostring(parsed), status) end
	local vcalendar = (parsed :: Component).comps[1]
	local found: Resource = {overrides = {}, timezones = tzTable(vcalendar)}
	for _, comp in vcalendar.comps do
		if comp.name == "VEVENT" then
			if prop(comp, "RECURRENCE-ID") then table.insert(found.overrides, comp)
			elseif found.master == nil then found.master = comp end
		end
	end
	return found
end

local function event(item: Resource, href: string, etag: string?, calendar: string): Options
	local object: Options = if item.master then toJson(item.master :: Component) else {}
	object.href, object.etag, object.calendar = href, etag, calendar
	if #item.overrides > 0 then
		object.overrides = {}
		for _, override in item.overrides do table.insert(object.overrides, toJson(override)) end
	end
	return object
end

-- The fields events.list returns for each instance; events.get returns every field.
local SUMMARY = {"UID", "SUMMARY", "LOCATION", "STATUS", "TRANSP", "CLASS", "ORGANIZER", "DTSTART", "DTEND", "DURATION", "RECURRENCE-ID", "RRULE"}

local function summary(comp: Component): Options
	local object: Options = {}
	for _, name in SUMMARY do
		local p = prop(comp, name)
		if p then object[string.lower(name)] = propValue(p, p.value) end
	end
	return object
end

local function address(value: string): string
	return string.lower((string.gsub(trim(value), "^[mM][aA][iI][lL][tT][oO]:", "")))
end

-- The account's own participation status, from the attendee matching its calendar user addresses.
local function partstat(comp: Component, addresses: {string}): string?
	for _, p in comp.props do
		if p.name == "ATTENDEE" and table.find(addresses, address(p.value)) then
			return string.upper(p.params.partstat or "NEEDS-ACTION")
		end
	end
	return nil
end

local function timeJson(t: Time, wall: number, tzid: string?): any
	if t.date then return isoDate(math.floor(wall / DAY)) end
	if t.utc then return isoWall(wall) .. "Z" end
	if tzid then return {value = isoWall(wall), tzid = tzid} end
	return isoWall(wall)
end

-- Expands a resource into the instances overlapping [from, to) in UTC. Dates and floating times
-- use the default zone. Cancelled occurrences stay, with their STATUS.
-- The UTC instant (or day, for dates) a RECURRENCE-ID or EXDATE names, as a comparable key.
local function occurrenceKey(p: Prop, timezones_: {[string]: Component}, zone: Zone): string?
	local t = timeOf(p, timezones_, zone)
	if t == nil then return nil end
	return if (t :: Time).date then "D" .. math.floor((t :: Time).wall / DAY) else tostring(instantOf(t :: Time))
end

-- At most cap instances: reaching it raises "instance limit", or, when first is set, "first found" to
-- stop at the first occurrence (expand=false needs only to know that one overlaps).
local function instances(item: Resource, from: number, to: number, default: Zone, addresses: {string}, base: Options, out: {Instance}, cap: number, first: boolean?)
	local function emit(comp: Component, startProp: Prop, startTime: Time, startWall: number, endValue: any, finish: number, recurrence: any?)
		local start = if startTime.date then toUtc(startWall, default) elseif startTime.utc then startWall else toUtc(startWall, startTime.zone)
		if finish > from and start < to or (finish == start and start >= from and start < to) then
			local object = summary(comp)
			object.dtstart = timeJson(startTime, startWall, startProp.params.tzid)
			if endValue ~= nil then object.dtend = endValue end
			if recurrence ~= nil then object["recurrence-id"] = recurrence end
			object.partstat = partstat(comp, addresses)
			for key, value in base do object[key] = value end
			table.insert(out, {item = object, start = start, finish = finish})
			if #out >= cap then error(if first then "first found" else "instance limit") end
		end
	end
	-- One component's own start and end, in UTC, with its DTEND as written.
	local function single(comp: Component, recurrence: any?)
		local startProp = prop(comp, "DTSTART")
		if startProp == nil then return end
		local startTime = timeOf(startProp :: Prop, item.timezones, default)
		if startTime == nil then return end
		local st = startTime :: Time
		local start = if st.date then toUtc(st.wall, default) else instantOf(st)
		local finish = start
		local endProp, durationProp = prop(comp, "DTEND"), prop(comp, "DURATION")
		if endProp then
			local endTime = timeOf(endProp :: Prop, item.timezones, default)
			if endTime then finish = if (endTime :: Time).date then toUtc((endTime :: Time).wall, default) else instantOf(endTime :: Time) end
		elseif durationProp then
			local days, seconds = duration((durationProp :: Prop).value)
			finish = if st.date then toUtc(st.wall + days * DAY, default) + seconds else toUtc(st.wall + days * DAY, st.zone) + seconds
		elseif st.date then
			finish = toUtc(st.wall + DAY, default)
		end
		emit(comp, startProp :: Prop, st, st.wall, nil, finish, recurrence)
	end
	-- The series first, so its earliest occurrence is the first found; then the changed occurrences.
	local function series()
		local master = item.master
		if master == nil then return end
		local startProp = prop(master :: Component, "DTSTART")
		local rrule = prop(master :: Component, "RRULE")
		local hasDates = false
		for _, p in (master :: Component).props do if p.name == "RDATE" then hasDates = true end end
		if startProp == nil or (rrule == nil and not hasDates) then
			single(master :: Component)
			return
		end
		local st = timeOf(startProp :: Prop, item.timezones, default)
		if st == nil then return end
		local startTime = st :: Time
		local zone = if startTime.date then default else startTime.zone
		-- The series' length: DTEND keeps an exact duration, DURATION's days and weeks are nominal.
		local exact, nominalDays, nominalSeconds = 0, 0, 0
		local endProp, durationProp = prop(master :: Component, "DTEND"), prop(master :: Component, "DURATION")
		local endTime: Time? = if endProp then timeOf(endProp :: Prop, item.timezones, default) else nil
		if endTime then
			if startTime.date then nominalDays = math.floor(((endTime :: Time).wall - startTime.wall) / DAY)
			else exact = instantOf(endTime :: Time) - instantOf(startTime) end
		elseif durationProp then
			nominalDays, nominalSeconds = duration((durationProp :: Prop).value)
		elseif startTime.date then
			nominalDays = 1
		end
		local span = exact + nominalSeconds + (nominalDays + 2) * DAY
		-- Wall-time window, widened for the zone's offset and the event's length.
		local fromWall, toWall = from - span - DAY, to + DAY
		local starts: {number} = {}
		-- A rule in another calendar scale (RSCALE, RFC 7529) keeps only its first occurrence.
		if rrule and not string.find(string.upper((rrule :: Prop).value), "RSCALE=", 1, true) then
			local utcOf = function(wall: number): number return if startTime.utc or startTime.date then wall else toUtc(wall, zone) end
			starts = expandRule((rrule :: Prop).value, startTime.wall, fromWall, toWall, math.huge, utcOf)
		else
			table.insert(starts, startTime.wall)
		end
		local excluded: {[string]: boolean} = {}
		for _, p in (master :: Component).props do
			if p.name == "RDATE" or p.name == "EXDATE" then
				for _, raw in values(p) do
					local wall, date, offset = parseWhen(string.match(raw, "^[^/]+") or raw)
					if wall then
						local key: string
						local at = wall :: number
						if date then
							key = "D" .. math.floor(at / DAY)
						else
							local instant = if offset ~= nil then at - offset else toUtc(at, zoneOf(p.params.tzid, item.timezones, zone))
							at = if startTime.date then instant else fromUtc(instant, zone)
							key = tostring(instant)
						end
						if p.name == "EXDATE" then
							excluded[key] = true
						elseif at >= fromWall and at < toWall then
							table.insert(starts, at)
						end
					end
				end
			end
		end
		local replaced: {[string]: boolean} = {}
		for _, override in item.overrides do
			local id = prop(override, "RECURRENCE-ID")
			local key = if id then occurrenceKey(id :: Prop, item.timezones, zone) else nil
			if key then replaced[key :: string] = true end
		end
		table.sort(starts)
		local last: number? = nil
		for _, wall in starts do
			if wall ~= last then
				last = wall
				local instant = if startTime.date then nil else (if startTime.utc then wall else toUtc(wall, zone))
				local key = if instant then tostring(instant) else "D" .. math.floor(wall / DAY)
				local day = "D" .. math.floor(wall / DAY)
				if not excluded[key] and not (excluded[day] == true) and not replaced[key] then
					local finish: number
					local endValue: any = nil
					if startTime.date then
						finish = toUtc(wall + nominalDays * DAY, default) + nominalSeconds
						if endTime then endValue = isoDate(math.floor(wall / DAY) + nominalDays) end
					elseif exact ~= 0 or endTime then
						finish = (instant :: number) + exact
						if endTime then
							local et = endTime :: Time
							endValue = timeJson(et, if et.utc then finish else fromUtc(finish, et.zone), (endProp :: Prop).params.tzid)
						end
					else
						finish = toUtc(wall + nominalDays * DAY, zone) + nominalSeconds
					end
					local recurrence = timeJson(startTime, wall, (startProp :: Prop).params.tzid)
					emit(master :: Component, startProp :: Prop, startTime, wall, endValue, finish, recurrence)
				end
			end
		end
	end
	series()
	for _, override in item.overrides do single(override) end
end

-- Discovery (RFC 6764, RFC 5397, RFC 4791 §6.2): the principal, its calendar home, then the home's
-- event calendars. Every operation starts here, so a caller's href is used only when it names one
-- of these calendars or an event directly inside one.
local PRINCIPAL = [[<?xml version="1.0" encoding="utf-8"?><D:propfind xmlns:D="DAV:"><D:prop><D:current-user-principal/></D:prop></D:propfind>]]
local HOME = [[<?xml version="1.0" encoding="utf-8"?><D:propfind xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><D:prop><C:calendar-home-set/><C:calendar-user-address-set/><C:schedule-inbox-URL/></D:prop></D:propfind>]]
local CALENDARS = [[<?xml version="1.0" encoding="utf-8"?><D:propfind xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" xmlns:CS="http://calendarserver.org/ns/" xmlns:A="http://apple.com/ns/ical/"><D:prop><D:resourcetype/><D:displayname/><C:calendar-description/><C:supported-calendar-component-set/><CS:getctag/><D:sync-token/><A:calendar-color/><A:calendar-order/><D:current-user-privilege-set/><C:calendar-timezone/><C:calendar-timezone-id/></D:prop></D:propfind>]]

-- A WebDAV address that names no principal is a fallback, used only when no other address names one.
local function principal(operation: string): string
	local fallback: string? = nil
	for index, start in STARTS do
		local target = start
		for hop = 0, 3 do
			local response = await(dav("PROPFIND", target, "0", PRINCIPAL)) :: HttpResponse
			local status = response.statusCode
			local location = header(response, "location")
			if status >= 300 and status < 400 and location then
				response.body:close()
				if hop == 3 then upstream(operation, SERVICE .. " redirected too many times", status) end
				-- A server behind a TLS proxy may redirect to http:// on its own host; Houston speaks only https.
				target = absolute(operation, (string.gsub(location :: string, "^[hH][tT][tT][pP]://", "https://")), target)
			elseif status == 207 then
				local _, found = davReply(operation, response)
				local href = if found[1] then hrefs(found[1].props["current-user-principal"])[1] else nil
				if href then return absolute(operation, href :: string, target) end
				if fallback == nil then fallback = target end
				break
			elseif status == 401 or (status == 403 and index == 1 and hop == 0) or status == 429 or status >= 500 then
				fail(operation, response, false, true)
			else
				response.body:close()
				break
			end
		end
	end
	if fallback then return fallback :: string end
	return upstream(operation, SERVICE .. " has no CalDAV service at " .. table.concat(STARTS, ", "))
end

local function discover(operation: string): Account
	local principalHref = principal(operation)
	local _, homes = davReply(operation, await(dav("PROPFIND", principalHref, "0", HOME)))
	local props = if homes[1] then homes[1].props else {}
	local home = absolute(operation, hrefs(props["calendar-home-set"])[1] or principalHref, principalHref)
	-- Collections end with /, so an event href is the calendar's plus one segment.
	if string.sub(home, -1) ~= "/" then home ..= "/" end
	local addresses: {string} = {}
	for _, item in hrefs(props["calendar-user-address-set"]) do
		if string.match(string.lower(item), "^mailto:") then table.insert(addresses, address(item)) end
	end
	local inboxHref = hrefs(props["schedule-inbox-URL"])[1]
	local inbox = if inboxHref then absolute(operation, inboxHref, principalHref) else nil
	local _, entries = davReply(operation, await(dav("PROPFIND", home, "1", CALENDARS)))
	local calendars: {Calendar} = {}
	for _, entry in entries do
		-- An entry on a host this connection may not reach is left out rather than failing discovery.
		local reachable, resolved = pcall(absolute, operation, entry.href, home)
		local href = if reachable then resolved :: string else home
		if string.sub(href, -1) ~= "/" then href ..= "/" end
		local kinds: {string} = {}
		for _, kind in (if entry.props.resourcetype then entry.props.resourcetype.children else NONE) :: {Element} do table.insert(kinds, kind.name) end
		local set = entry.props["supported-calendar-component-set"]
		local comps: {string}? = nil
		if set ~= nil then
			comps = {}
			for _, comp in children(set, CALDAV, "comp") do table.insert(comps :: {string}, string.upper(comp.attributes.name or "")) end
		end
		if href ~= home and table.find(kinds, "calendar") and (comps == nil or table.find(comps :: {string}, "VEVENT")) then
			local calendar: Calendar = {href = href, resourcetype = array(kinds), ["supported-calendar-component-set"] = if comps then array(comps :: {string}) else nil}
			for _, name in {"displayname", "calendar-description", "calendar-color", "calendar-order", "getctag", "sync-token", "calendar-timezone-id"} do
				local value = entry.props[name]
				if value ~= nil and trim(value.text) ~= "" then calendar[name] = trim(value.text) end
			end
			local zone = entry.props["calendar-timezone"]
			if calendar["calendar-timezone-id"] == nil and zone ~= nil and trim(zone.text) ~= "" then
				local ok, parsed = pcall(parseIcal, zone.text)
				if ok then
					calendar["calendar-timezone-id"] = next(tzTable((parsed :: Component).comps[1]))
				end
			end
			local privileges: {string} = {}
			for _, privilege in children(entry.props["current-user-privilege-set"], DAV, "privilege") do
				for _, item in privilege.children do table.insert(privileges, item.name) end
			end
			calendar["current-user-privilege-set"] = array(privileges)
			table.insert(calendars, calendar)
			if #calendars > MAX_DISCOVERED then upstream(operation, "the account has more than " .. MAX_DISCOVERED .. " calendars") end
		end
	end
	return {home = home, addresses = addresses, calendars = calendars, inbox = inbox}
end

-- Operations.
local function zoneOption(value: any): Zone?
	if value == nil then return nil end
	local name = text(value, "timeZone")
	assert(known(name), "timeZone must be an IANA time zone name, such as Europe/Paris")
	return {name = name}
end

local function instant(value: any, field: string, zone: Zone): number
	local wall, date, offset = parseWhen(text(value, field))
	assert(wall ~= nil and not date, field .. " must be a date and time such as 2026-12-07T00:00:00Z")
	if offset ~= nil then return (wall :: number) - offset end
	return toUtc(wall :: number, zone)
end

local function calendarZone(calendar: Calendar, override: Zone?): Zone
	if override then return override :: Zone end
	local name = calendar["calendar-timezone-id"]
	if type(name) == "string" and ianaName(name) then return {name = ianaName(name)} end
	return UTC
end

-- Whether two addresses name the same collection or resource. Hosts may differ: iCloud names one
-- calendar on both caldav.icloud.com and its partition host, and reach() already vetted both.
local function samePath(a: string, b: string): boolean
	local _, pathA = split(a)
	local _, pathB = split(b)
	return pathA == pathB or pathA .. "/" == pathB or pathA == pathB .. "/"
end

-- The account's calendars that a caller's href names, or all of them up to MAX_CALENDARS.
local function chosen(operation: string, account: Account, href: any): {Calendar}
	if href == nil then
		if #account.calendars > MAX_CALENDARS then
			upstream(operation, "the account has more than " .. MAX_CALENDARS .. " calendars: name the ones to read")
		end
		return account.calendars
	end
	local target = absolute(operation, text(href, "calendar"), account.home)
	if string.sub(target, -1) ~= "/" then target ..= "/" end
	for _, calendar in account.calendars do
		if samePath(calendar.href, target) then return {calendar} end
	end
	error("calendar " .. string.sub(target, 1, 300) .. " is not one of the account's event calendars; use calendars.list")
end

-- The calendar holding an event's href, which must name a resource directly inside it: one segment,
-- without dot segments or the escapes a server could read as another path (%2F, %5C, %2E, %25).
local function holder(operation: string, account: Account, href: any): (string, Calendar)
	local target = absolute(operation, text(href, "href"), account.home)
	local _, path = split(target)
	for _, calendar in account.calendars do
		local origin, base = split(calendar.href)
		local rest = string.sub(path, #base + 1)
		if string.sub(path, 1, #base) == base and rest ~= "" and rest ~= "." and rest ~= ".." and not string.find(rest, "[/\\]")
			and not string.find(string.upper(rest), "%%2[FE5]") and not string.find(string.upper(rest), "%%5C") then
			-- The request goes to the host that serves the calendar.
			return "https://" .. origin .. path, calendar
		end
	end
	error("href " .. string.sub(target, 1, 300) .. " is not an event in one of the account's calendars; use events.list")
end

local function query(from: number, to: number): string
	return string.format([[<?xml version="1.0" encoding="utf-8"?><C:calendar-query xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><D:prop><D:getetag/><C:calendar-data/></D:prop><C:filter><C:comp-filter name="VCALENDAR"><C:comp-filter name="VEVENT"><C:time-range start="%s" end="%s"/></C:comp-filter></C:comp-filter></C:filter></C:calendar-query>]],
		compact(from, false) .. "Z", compact(to, false) .. "Z")
end

local function limit(operation: string, problem: any)
	local message = tostring(problem)
	if string.find(message, "candidate limit", 1, true) then
		upstream(operation, "a recurring event repeats too often for that range: narrow the time range")
	elseif string.find(message, "instance limit", 1, true) then
		upstream(operation, "more than " .. MAX_INSTANCES .. " events in that range: narrow the time range or name one calendar")
	end
end

-- Instances (or, without expand, stored events) of the calendars overlapping [from, to), by start.
-- An event the connector cannot read comes last, as {href, etag, calendar, error}, rather than
-- failing the whole list.
local function collect(operation: string, account: Account, calendars: {Calendar}, from: number, to: number, zone: Zone?, expand: boolean): {Instance}
	local found: {Instance} = {}
	local function flag(base: Options, problem: any)
		local flagged = table.clone(base) :: Options
		flagged.error = "could not read this " .. (if base.href then "event" else "calendar") .. ": " .. string.sub(tostring(problem), 1, 200)
		table.insert(found, {item = flagged, start = math.huge, finish = math.huge})
	end
	-- Floating times and dates may lie up to a day either side of their UTC reading.
	local body = query(from - DAY, to + DAY)
	batched(calendars, function(calendar: Calendar) return dav("REPORT", calendar.href, "1", body) end, function(calendar: Calendar, response: HttpResponse)
		-- A calendar shared for free/busy only refuses the query; the other calendars still count.
		if response.statusCode == 403 then
			flag({calendar = calendar.href}, "HTTP 403 " .. tostring(condition(await(response.body:readPrefix(4096))) or "forbidden"))
			return
		end
		local _, entries = davReply(operation, response)
		local default = calendarZone(calendar, zone)
		for _, entry in entries do
			local data = entry.props["calendar-data"]
			if data ~= nil and trim(data.text) ~= "" then
				local href = absolute(operation, entry.href, calendar.href)
				local etag = if entry.props.getetag then trim(entry.props.getetag.text) else nil
				local base = {href = href, etag = etag, calendar = calendar.href}
				-- Each event expands on its own, so one that fails adds nothing but its error.
				local own: {Instance} = {}
				local item: Resource? = nil
				local ok, problem = pcall(function(): any
					item = resource(operation, data.text, 207)
					instances(item :: Resource, from, to, default, account.addresses, base, own, if expand then MAX_INSTANCES - #found + 1 else 1, not expand)
					return nil
				end)
				if not ok and not expand and string.find(tostring(problem), "first found", 1, true) then ok = true end
				if ok and not expand and #own > 0 then
					-- A stored event appears once, with its summary fields and its first overlapping time.
					local stored = item :: Resource
					local comp = (stored.master or stored.overrides[1]) :: Component
					local object = summary(comp)
					object.partstat = partstat(comp, account.addresses)
					for key, value in base do object[key] = value end
					own = {{item = object, start = own[1].start, finish = own[1].finish}}
				end
				if ok then
					for _, instance in own do table.insert(found, instance) end
					if #found > MAX_INSTANCES then limit(operation, "instance limit") end
				else
					limit(operation, problem)
					flag(base, problem)
				end
			end
		end
	end)
	local function key(item: Options): string
		local title = item.summary
		return tostring(if type(title) == "table" then title.value else title)
	end
	table.sort(found, function(a: Instance, b: Instance): boolean
		if a.start ~= b.start then return a.start < b.start end
		return key(a.item) < key(b.item)
	end)
	return found
end

local EVENT_WRITES = houston.allows("events:write")
local CALENDAR_WRITES = houston.allows("calendars:write")
local READ = {readOnlyHint = true, openWorldHint = true}
local WRITE = {readOnlyHint = false, destructiveHint = false, openWorldHint = true}
local DESTRUCTIVE = {readOnlyHint = false, destructiveHint = true, openWorldHint = true}
local HREF = {type = "string", minLength = 1, description = "An https URL from calendars.list or events.list."}
local INSTANT = {type = "string", minLength = 1, description = "Date and time, such as 2026-12-07T00:00:00Z or 2026-12-07T00:00:00+01:00; without an offset, in timeZone, else UTC."}
local ZONE = {type = "string", minLength = 1, description = "IANA time zone, such as Europe/Paris, for start and end without an offset (else UTC), and for floating times and all-day events (else the calendar's time zone, then UTC)."}
local EVENT_HREF = EXAMPLE .. "4f1c2a.ics"

local help = {
	text = ABOUT .. [[ Operations take one options object and return completed values: use them
directly, without await. Calendars and events are named by href, the https URL calendars.list and
events.list return. Events are JSON keyed by lowercase iCalendar (RFC 5545) property names: text is
unescaped; dates are 2026-12-07 (all day); date-times are 2026-12-07T08:00:00Z in UTC, a floating
2026-12-07T09:00:00, or {value='2026-12-07T09:00:00', tzid='Europe/Paris'}. Parameters such as tzid,
partstat or cn sit beside value; properties that may repeat (attendee, categories, comment, contact,
exdate, rdate, resources, attach, related-to) are arrays; alarms are valarm. Luau reserves end:
write ['end'] for the time range. events.list expands recurring events into their occurrences,
each with recurrence-id; partstat is the account's own reply to an invitation. Calendar properties
keep their WebDAV names (displayname, calendar-color, sync-token, current-user-privilege-set).
Limits: 64 calendars per list, a 2 MiB reply per request, 1000 events per list, 500 changes per call; narrow
the time range or name one calendar beyond them. Errors report the server's HTTP status and WebDAV
precondition; 429 and transient server errors on reads are retryable.]] .. (if EVENT_WRITES then [[

Writes take the same JSON: a property is a value, {value=..., parameter=...}, or an array of them;
valarm is an array of alarm objects. Date-times with an offset are written in UTC; tzid must be an
IANA name, and the connector adds its VTIMEZONE. Each write reads the event first and changes only
the properties named, keeping alarms and properties it does not know. When an event has attendees,
servers that schedule (iCloud, Fastmail, Nextcloud) email them, or email the organizer for a reply;
sendInvitations=false prevents that. A failed or timed-out write may already have been applied:
check with events.get before repeating it; repeating events.create with the same event fails with
HTTP 412 instead of adding a duplicate.]] else ""),
	functions = {} :: {[string]: any},
	namespaces = {
		calendars = if CALENDAR_WRITES then "List, create and delete calendars, and read free/busy time." else "List the account's calendars and their free/busy time.",
		events = if EVENT_WRITES then "Read, create, change and delete events, and answer invitations." else "Read events, the occurrences of recurring events, and changes since a sync-token.",
	},
}
local calendars = {help = {text = help.namespaces.calendars, functions = {} :: {[string]: any}}}
local events = {help = {text = help.namespaces.events, functions = {} :: {[string]: any}}}
local exports: {[string]: any} = {help = help, calendars = calendars, events = events}

calendars.help.functions.list = {
	description = "List the account's event calendars, including calendars others share with it, with their WebDAV properties, and the account's calendar-home-set and calendar-user-address-set (its own addresses). Task lists and subscribed calendars are left out. A calendar without write, write-content or all in current-user-privilege-set is read-only.",
	inputSchema = {type = "object", properties = {}, additionalProperties = false, examples = {{}}},
	annotations = READ,
}
function calendars.list(opts: Options?): Options
	options(opts, "calendars.list", {})
	local account = discover("calendars.list")
	local addresses = array({})
	for _, item in account.addresses do table.insert(addresses, "mailto:" .. item) end
	return {calendars = array(account.calendars), ["calendar-home-set"] = account.home, ["calendar-user-address-set"] = addresses}
end

calendars.help.functions.freeBusy = {
	description = "Busy time in [start, end) across the account's calendars, or those named, merged into UTC periods: {freebusy = {{start, ['end'], fbtype}}}. fbtype is BUSY, or BUSY-TENTATIVE for tentative events and invitations the account answered tentatively. Transparent and cancelled events and declined invitations are free.",
	inputSchema = {
		type = "object",
		properties = {start = INSTANT, ["end"] = INSTANT, calendars = {type = "array", items = HREF, minItems = 1}, timeZone = ZONE},
		required = {"start", "end"}, additionalProperties = false,
		examples = {{start = "2026-12-07T00:00:00Z", ["end"] = "2026-12-12T00:00:00Z"}, {start = "2026-12-07T08:00:00", ["end"] = "2026-12-07T18:00:00", calendars = {EXAMPLE}, timeZone = "Europe/Paris"}},
	},
	annotations = READ,
}
function calendars.freeBusy(opts: Options): Options
	local args = options(opts, "calendars.freeBusy", {"start", "end", "calendars", "timeZone"})
	local zone = zoneOption(args.timeZone)
	local from = instant(args.start, "start", zone or UTC)
	local to = instant(args["end"], "end", zone or UTC)
	assert(to > from, "end must be after start")
	local account = discover("calendars.freeBusy")
	local selected: {Calendar} = {}
	if args.calendars ~= nil then
		assert(type(args.calendars) == "table" and #args.calendars > 0, "calendars must be a nonempty array of hrefs")
		for _, href in args.calendars do
			local calendar = chosen("calendars.freeBusy", account, href)[1]
			if not table.find(selected, calendar) then table.insert(selected, calendar) end
		end
		assert(#selected <= MAX_CALENDARS, "name at most " .. MAX_CALENDARS .. " calendars")
	else
		selected = chosen("calendars.freeBusy", account, nil)
	end
	local periods: {[string]: {{number}}} = {BUSY = {}, ["BUSY-TENTATIVE"] = {}}
	for _, found in collect("calendars.freeBusy", account, selected, from, to, zone, true) do
		local item = found.item
		local status = string.upper(tostring(item.status or ""))
		local reply = string.upper(tostring(item.partstat or ""))
		if string.upper(tostring(item.transp or "OPAQUE")) ~= "TRANSPARENT" and status ~= "CANCELLED" and reply ~= "DECLINED" then
			local kind = if status == "TENTATIVE" or reply == "TENTATIVE" then "BUSY-TENTATIVE" else "BUSY"
			table.insert(periods[kind], {math.max(found.start, from), math.min(found.finish, to)})
		end
	end
	local merged: {{period: {number}, kind: string}} = {}
	for _, kind in {"BUSY", "BUSY-TENTATIVE"} do
		local list = periods[kind]
		table.sort(list, function(a, b) return a[1] < b[1] end)
		local current: {number}? = nil
		for _, period in list do
			local open = current
			if open ~= nil and period[1] <= open[2] then
				open[2] = math.max(open[2], period[2])
			else
				local fresh = {period[1], period[2]}
				current = fresh
				table.insert(merged, {period = fresh, kind = kind})
			end
		end
	end
	table.sort(merged, function(a, b) return a.period[1] < b.period[1] end)
	local out = array({})
	for _, entry in merged do
		if entry.period[2] > entry.period[1] then
			table.insert(out, {start = isoWall(entry.period[1]) .. "Z", ["end"] = isoWall(entry.period[2]) .. "Z", fbtype = entry.kind})
		end
	end
	return {freebusy = out}
end

events.help.functions.list = {
	description = "List events overlapping [start, end) in the account's event calendars, or the one named, sorted by start. Recurring events are expanded into occurrences, each carrying recurrence-id; expand=false returns each stored event once, with its rrule. Each item has href, etag and calendar, and summary fields (uid, summary, location, status, transp, class, organizer, dtstart, dtend or duration, partstat); events.get returns every field.",
	inputSchema = {
		type = "object",
		properties = {start = INSTANT, ["end"] = INSTANT, calendar = HREF, expand = {type = "boolean", default = true}, timeZone = ZONE},
		required = {"start", "end"}, additionalProperties = false,
		examples = {{start = "2026-12-07T00:00:00Z", ["end"] = "2026-12-14T00:00:00Z"}, {start = "2026-12-01T00:00:00", ["end"] = "2027-01-01T00:00:00", calendar = EXAMPLE, timeZone = "Europe/Paris", expand = false}},
	},
	annotations = READ,
}
function events.list(opts: Options): {any}
	local args = options(opts, "events.list", {"start", "end", "calendar", "expand", "timeZone"})
	local zone = zoneOption(args.timeZone)
	local from = instant(args.start, "start", zone or UTC)
	local to = instant(args["end"], "end", zone or UTC)
	assert(to > from, "end must be after start")
	assert(args.expand == nil or type(args.expand) == "boolean", "expand must be a boolean")
	local account = discover("events.list")
	local found = collect("events.list", account, chosen("events.list", account, args.calendar), from, to, zone, args.expand ~= false)
	local items = array({})
	for _, entry in found do table.insert(items, entry.item) end
	return items
end

events.help.functions.get = {
	description = "Read one event by href: every iCalendar property of the stored event, with href, etag and calendar, and overrides, the changed occurrences of a recurring event, each with recurrence-id. An invitation to single occurrences has overrides only.",
	inputSchema = {type = "object", properties = {href = HREF}, required = {"href"}, additionalProperties = false, examples = {{href = EVENT_HREF}}},
	annotations = READ,
}
function events.get(opts: Options): Options
	local args = options(opts, "events.get", {"href"})
	local account = discover("events.get")
	local href, calendar = holder("events.get", account, args.href)
	local response = await(http.request({method = "GET", url = href})) :: HttpResponse
	if response.statusCode ~= 200 then fail("events.get", response, false) end
	local item = resource("events.get", read("events.get", response), 200)
	return event(item, href, header(response, "etag"), calendar.href)
end

local function sync(token: string): string
	return [[<?xml version="1.0" encoding="utf-8"?><D:sync-collection xmlns:D="DAV:"><D:sync-token>]] .. escapeXml(token)
		.. [[</D:sync-token><D:sync-level>1</D:sync-level><D:prop><D:getetag/></D:prop></D:sync-collection>]]
end

local function multiget(paths: {string}): string
	local parts = {[[<?xml version="1.0" encoding="utf-8"?><C:calendar-multiget xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><D:prop><D:getetag/><C:calendar-data/></D:prop>]]}
	for _, path in paths do table.insert(parts, "<D:href>" .. escapeXml(path) .. "</D:href>") end
	table.insert(parts, "</C:calendar-multiget>")
	return table.concat(parts)
end

events.help.functions.changes = {
	description = "Events changed or removed in one calendar since a sync-token (RFC 6578): {['sync-token'], changed, removed}. changed holds each changed event as events.get returns it; removed holds hrefs. Start from the sync-token calendars.list returns, then pass each call's sync-token to the next. A refused token means the server forgot it: list the calendar again and restart from calendars.list.",
	inputSchema = {
		type = "object", properties = {calendar = HREF, ["sync-token"] = {type = "string", minLength = 1, description = "From calendars.list or the previous events.changes call."}},
		required = {"calendar", "sync-token"}, additionalProperties = false,
		examples = {{calendar = EXAMPLE, ["sync-token"] = "http://sabre.io/ns/sync/42"}},
	},
	annotations = READ,
}
function events.changes(opts: Options): Options
	local args = options(opts, "events.changes", {"calendar", "sync-token"})
	local token = text(args["sync-token"], "sync-token")
	local account = discover("events.changes")
	local calendar = chosen("events.changes", account, text(args.calendar, "calendar"))[1]
	local changed: {string} = {}
	local removed = array({})
	for _ = 1, 5 do
		local response = await(dav("REPORT", calendar.href, "0", sync(token))) :: HttpResponse
		if response.statusCode ~= 207 then
			local status = response.statusCode
			local snippet = await(response.body:readPrefix(4096))
			if status == 412 or ((status == 400 or status == 403 or status == 409) and condition(snippet) == "valid-sync-token") then
				upstream("events.changes", SERVICE .. " no longer knows that sync-token: list the calendar's events again, then start from the sync-token calendars.list returns", status)
			end
			fail("events.changes", response, false, nil, snippet)
		end
		local top, entries = davReply("events.changes", response)
		-- RFC 6578 §3.6: a 507 entry means the server sent only part of the changes; ask again
		-- from the token it returned.
		local truncated = false
		for _, entry in entries do
			local href = absolute("events.changes", entry.href, calendar.href)
			if entry.status == 507 then
				truncated = true
			elseif href == calendar.href or href .. "/" == calendar.href then
				continue
			elseif entry.status == 404 then
				table.insert(removed, href)
			elseif entry.props.getetag and not table.find(changed, href) then
				table.insert(changed, href)
			end
		end
		local next = child(top, DAV, "sync-token")
		token = if next then trim(next.text) else token
		if #changed > MAX_CHANGES then upstream("events.changes", "more than " .. MAX_CHANGES .. " changes: list the calendar's events again, then start from the sync-token calendars.list returns") end
		if not truncated then break end
	end
	local events_ = array({})
	local batches: {{string}} = {}
	for index = 1, #changed, 100 do table.insert(batches, table.move(changed, index, math.min(index + 99, #changed), 1, {})) end
	local answered: {[string]: boolean} = {}
	batched(batches, function(batch: {string})
		local paths: {string} = {}
		for _, href in batch do table.insert(paths, (select(2, split(href)))) end
		return dav("REPORT", calendar.href, "1", multiget(paths))
	end, function(_, response: HttpResponse)
		local _, entries = davReply("events.changes", response)
		for _, entry in entries do
			local data = entry.props["calendar-data"]
			local href = absolute("events.changes", entry.href, calendar.href)
			if data ~= nil and trim(data.text) ~= "" then
				answered[href] = true
				local etag = if entry.props.getetag then trim(entry.props.getetag.text) else nil
				local ok, item = pcall(resource, "events.changes", data.text, 207)
				if not ok then
					table.insert(events_, {href = href, etag = etag, calendar = calendar.href, error = "could not read this event: " .. string.sub(tostring(item), 1, 200)})
				elseif (item :: Resource).master or #(item :: Resource).overrides > 0 then
					table.insert(events_, event(item :: Resource, href, etag, calendar.href))
				end
			end
		end
	end)
	-- Servers such as sabre leave out a deleted href instead of answering 404 for it.
	for _, href in changed do
		if not answered[href] then table.insert(removed, href) end
	end
	return {["sync-token"] = token, changed = events_, removed = removed}
end

-- iCalendar writing (RFC 5545 §3.1). Lines a write leaves alone keep their parsed text; new ones
-- are folded at 75 octets without splitting a UTF-8 sequence.
local function fold(line: string): string
	if #line <= 75 then return line end
	local parts: {string} = {}
	local start, limit = 1, 75
	while start <= #line do
		local stop = math.min(start + limit - 1, #line)
		while stop < #line and stop > start and bit32.band(string.byte(line, stop + 1), 0xC0) == 0x80 do stop -= 1 end
		table.insert(parts, string.sub(line, start, stop))
		start, limit = stop + 1, 74
	end
	return table.concat(parts, "\r\n ")
end

local function lineOf(p: Prop): string
	if p.line then return p.line :: string end
	local keys: {string} = {}
	for key in p.params do table.insert(keys, key) end
	table.sort(keys)
	local parts = {p.name}
	local function quoted(value: string): string
		return if string.find(value, "[:;,]") then "\"" .. value .. "\"" else value
	end
	for _, key in keys do
		local value = p.params[key]
		local list = if p.lists then (p.lists :: {[string]: {string}})[key] else nil
		local written: {string} = {}
		if list and table.concat(list, ",") == value then
			for _, item in list do table.insert(written, quoted(item)) end
		else
			written = {quoted(value)}
		end
		table.insert(parts, ";" .. string.upper(key) .. "=" .. table.concat(written, ","))
	end
	return table.concat(parts) .. ":" .. p.value
end

local function serialize(comp: Component, out: {string})
	table.insert(out, "BEGIN:" .. comp.name)
	for _, p in comp.props do table.insert(out, fold(lineOf(p))) end
	for _, sub in comp.comps do serialize(sub, out) end
	table.insert(out, "END:" .. comp.name)
end

local function icalText(calendar: Component): string
	local out: {string} = {}
	serialize(calendar, out)
	return table.concat(out, "\r\n") .. "\r\n"
end

local function setParam(p: Prop, key: string, value: string?)
	if p.params[key] ~= value then
		p.params[key] = value :: any
		p.line = nil
	end
end

-- RFC 9110 IMF-fixdate, such as Fri, 04 Dec 2026 10:00:00 GMT, as UTC wall seconds.
local MONTHS: {[string]: number} = {Jan = 1, Feb = 2, Mar = 3, Apr = 4, May = 5, Jun = 6, Jul = 7, Aug = 8, Sep = 9, Oct = 10, Nov = 11, Dec = 12}
local function now(): string?
	if serverDate == nil then return nil end
	local d, mon, y, h, mi, s = string.match(serverDate :: string, "^%a+, (%d%d) (%a%a%a) (%d%d%d%d) (%d%d):(%d%d):(%d%d) GMT$")
	if d == nil or MONTHS[mon :: string] == nil then return nil end
	return compact(daysFromCivil(tonumber(y) :: number, MONTHS[mon :: string], tonumber(d) :: number) * DAY
		+ (tonumber(h) :: number) * 3600 + (tonumber(mi) :: number) * 60 + (tonumber(s) :: number), false) .. "Z"
end

-- JSON to content lines. A property is a value, {value=..., parameter=...}, or an array of them.
-- Result fields, and names that would restructure the calendar object rather than set a property.
local NOT_PROPERTIES: {[string]: boolean} = {href = true, etag = true, calendar = true, overrides = true, partstat = true,
	begin = true, ["end"] = true, version = true, prodid = true, calscale = true, method = true}

-- Canonical IANA names, so TZID parameters match the VTIMEZONE tz.vtimezone writes.
local canonicalNames: {[string]: string} = {}
local function canonical(name: string): string
	if canonicalNames[name] == nil then
		canonicalNames[name] = string.match(tz.vtimezone(name, "2000-01-01T00:00:00Z"), "TZID:([^\r\n]+)") or name
	end
	return canonicalNames[name]
end

local function plain(value: string, field: string): string
	assert(not string.find(value, "[%z\1-\8\10-\31\127]"), field .. " must not contain control characters")
	return value
end

-- tzids records each TZID used, with the earliest UTC instant written in it.
local function toProps(key: string, value: any, tzids: {[string]: number}): {Prop}
	assert(type(key) == "string" and string.match(key, "^[a-z][a-z0-9%-]*$"), "property names are lowercase iCalendar names, such as summary or dtstart")
	assert(not NOT_PROPERTIES[key], key .. " is not an iCalendar property")
	local name = string.upper(key)
	local entries: {any} = if type(value) == "table" and value.value == nil then value else {value}
	assert(REPEATED[name] or string.sub(name, 1, 2) == "X-" or #entries <= 1, key .. " takes one value")
	local found: {Prop} = {}
	for _, entry in entries do
		local raw: any = if type(entry) == "table" then entry.value else entry
		assert(type(raw) == "string" or type(raw) == "number" or type(raw) == "boolean", key .. " values must be strings, numbers or {value=...}")
		local params: {[string]: string} = {}
		if type(entry) == "table" then
			for param, setting in entry do
				if param ~= "value" then
					assert(type(param) == "string" and string.match(param, "^[a-z][a-z0-9%-]*$") and param ~= "value", key .. " parameters are lowercase names")
					assert(type(setting) == "string", key .. "." .. param .. " must be a string")
					assert(not string.find(setting, "[%c\"]"), key .. "." .. param .. " must not contain quotes or control characters")
					params[param] = setting
				end
			end
		end
		local text = tostring(raw)
		if DATES[name] then
			local wall, date, offset = parseWhen(text)
			assert(wall ~= nil, key .. " must be a date such as 2026-12-07 or a date and time such as 2026-12-07T09:00:00")
			if date then
				assert(params.tzid == nil, key .. " is a date and takes no tzid")
				params.value = "DATE"
				text = compact(wall :: number, true)
			elseif offset ~= nil then
				assert(params.tzid == nil, key .. " has an offset and takes no tzid")
				text = compact((wall :: number) - offset, false) .. "Z"
			else
				text = compact(wall :: number, false)
				local tzid = params.tzid
				if tzid ~= nil then
					assert(known(tzid), key .. ".tzid must be an IANA time zone name, such as Europe/Paris")
					tzid = canonical(tzid)
					params.tzid = tzid
					local at = toUtc(wall :: number, {name = tzid})
					tzids[tzid] = math.min(tzids[tzid] or math.huge, at)
				end
			end
		elseif RAW[name] then
			text = plain(text, key)
			-- Results leave out VALUE; these values say which one applies (RFC 5545 §3.8.6.3, RFC 7986).
			local wall, date, offset = parseWhen(text)
			if name == "TRIGGER" and wall ~= nil and not date then
				params.value = "DATE-TIME"
				text = compact((wall :: number) - (offset or 0), false) .. "Z"
			elseif name == "ATTACH" and params.encoding then
				params.value = "BINARY"
			elseif name == "CONFERENCE" or name == "IMAGE" then
				params.value = "URI"
			end
		else
			assert(not string.find(text, "[%z\1-\8\11-\31\127]"), key .. " must not contain control characters other than line breaks")
			text = (string.gsub(text, "[\\;,\n]", {["\\"] = "\\\\", [";"] = "\\;", [","] = "\\,", ["\n"] = "\\n"}))
		end
		table.insert(found, {name = name, params = params, value = text})
	end
	return found
end

local function alarms(value: any, tzids: {[string]: number}): {Component}
	assert(type(value) == "table", "valarm must be an array of alarm objects")
	local found: {Component} = {}
	for _, alarm in value do
		assert(type(alarm) == "table" and alarm.value == nil, "valarm must be an array of alarm objects")
		local comp: Component = {name = "VALARM", props = {}, comps = {}}
		local keys: {string} = {}
		for key in alarm do table.insert(keys, key) end
		table.sort(keys)
		for _, key in keys do
			for _, p in toProps(key, alarm[key], tzids) do table.insert(comp.props, p) end
		end
		table.insert(found, comp)
	end
	return found
end

-- Replaces each named property (or the alarms) of comp, or removes them when removing.
local function assign(comp: Component, values: Options, tzids: {[string]: number}, removing: boolean)
	local keys: {string} = {}
	for key in values do table.insert(keys, key) end
	table.sort(keys)
	for _, key in keys do
		local value = values[key]
		if key == "valarm" then
			local kept: {Component} = {}
			for _, sub in comp.comps do if sub.name ~= "VALARM" then table.insert(kept, sub) end end
			if not removing then for _, alarm in alarms(value, tzids) do table.insert(kept, alarm) end end
			comp.comps = kept
		else
			local name = string.upper(key)
			local fresh: {Prop} = if removing then {} else toProps(key, value, tzids)
			-- An event has DTEND or DURATION, never both (RFC 5545 §3.6.1).
			local other = if removing then nil elseif name == "DTEND" then "DURATION" elseif name == "DURATION" then "DTEND" else nil
			local kept: {Prop} = {}
			local placed = false
			for _, p in comp.props do
				if p.name == other then
					continue
				elseif p.name ~= name then
					table.insert(kept, p)
				elseif not placed then
					for _, item in fresh do table.insert(kept, item) end
					placed = true
				end
			end
			if not placed then for _, item in fresh do table.insert(kept, item) end end
			comp.props = kept
		end
	end
end

local function stamp(comp: Component, names: {string})
	local at = now()
	if at == nil then return end
	for _, name in names do assign(comp, {[string.lower(name)] = at :: string}, {}, false) end
end

-- Adds a VTIMEZONE for each TZID the calendar uses but does not define.
local function timezones(calendar: Component, tzids: {[string]: number})
	local defined = tzTable(calendar)
	local names: {string} = {}
	for name in tzids do if not defined[name] then table.insert(names, name) end end
	table.sort(names)
	for index, name in names do
		local text = tz.vtimezone(name, isoWall(tzids[name]) .. "Z")
		local parsed = parseIcal("BEGIN:VCALENDAR\r\n" .. text .. "END:VCALENDAR\r\n")
		table.insert(calendar.comps, index, parsed.comps[1].comps[1])
	end
end

local function vevents(calendar: Component): {Component}
	local found: {Component} = {}
	for _, comp in calendar.comps do if comp.name == "VEVENT" then table.insert(found, comp) end end
	return found
end

-- A server that names no address for the account (Radicale) does no scheduling: every event is its own.
local function organizes(comp: Component, addresses: {string}): boolean
	local organizer = prop(comp, "ORGANIZER")
	return organizer == nil or #addresses == 0 or table.find(addresses, address((organizer :: Prop).value)) ~= nil
end

-- Whether the server tells this event's attendees about changes: some attendee lacks
-- SCHEDULE-AGENT=CLIENT (RFC 6638 §7.1). Switching an existing attendee to CLIENT would itself make
-- the server send them a cancellation (§3.2.1.2), so writes never change it.
local function scheduled(calendar: Component): boolean
	for _, comp in vevents(calendar) do
		for _, p in comp.props do
			local agent = p.params["schedule-agent"]
			if p.name == "ATTENDEE" and (agent == nil or string.upper(agent) ~= "CLIENT") then return true end
		end
	end
	return false
end

local function sendOption(value: any): boolean
	assert(value == nil or type(value) == "boolean", "sendInvitations must be a boolean")
	return value ~= false
end

-- Reads an event for a write: its URL, calendar, parsed VCALENDAR and current ETag.
local function fetch(operation: string, account: Account, href: any, etag: any): (string, Calendar, Component, string?)
	local target, calendar = holder(operation, account, href)
	local response = await(http.request({method = "GET", url = target})) :: HttpResponse
	if response.statusCode ~= 200 then fail(operation, response, false) end
	local current = header(response, "etag")
	local ok, parsed = pcall(parseIcal, read(operation, response))
	if not ok then upstream(operation, SERVICE .. " returned invalid iCalendar data: " .. tostring(parsed), 200) end
	if etag ~= nil then
		assert(type(etag) == "string" and string.match(etag, "^W?/?\".*\"$"), "etag must be a quoted ETag from events.list or events.get")
		-- A proxy that compresses replies may weaken ETags (W/"x"); the value is what identifies them.
		if current ~= nil and string.gsub(current, "^W/", "") ~= string.gsub(etag, "^W/", "") then
			upstream(operation, "the event changed since that etag was read: read it again with events.get", 412)
		end
	end
	return target, calendar, (parsed :: Component).comps[1], current or etag
end

local function strong(response: HttpResponse): string?
	local etag = header(response, "etag")
	return if etag and string.sub(etag, 1, 2) ~= "W/" then etag else nil
end

local function put(operation: string, href: string, calendar: Component, conditions: HttpHeaders): HttpResponse
	local headers: HttpHeaders = {["Content-Type"] = {"text/calendar; charset=utf-8"}}
	for key, value in conditions do headers[key] = value end
	local response = await(http.request({method = "PUT", url = href, headers = headers, body = icalText(calendar)})) :: HttpResponse
	if response.statusCode < 200 or response.statusCode > 204 then fail(operation, response, true) end
	response.body:close()
	return response
end

local function ifMatch(etag: string?): HttpHeaders
	-- If-Match compares strongly, so a proxy-weakened W/"x" is sent as the "x" the server issued.
	return if etag then {["If-Match"] = {(string.gsub(etag :: string, "^W/", ""))}} else {}
end

-- Copies share nothing with the original, so editing an override never changes its series.
local function copyProp(p: Prop): Prop
	return {name = p.name, params = table.clone(p.params), value = p.value, line = p.line, lists = p.lists}
end

local function copyComponent(comp: Component): Component
	local copy: Component = {name = comp.name, props = {}, comps = {}}
	for _, p in comp.props do table.insert(copy.props, copyProp(p)) end
	for _, sub in comp.comps do table.insert(copy.comps, copyComponent(sub)) end
	return copy
end

local function master(calendar: Component): Component?
	for _, comp in vevents(calendar) do if prop(comp, "RECURRENCE-ID") == nil then return comp end end
	return nil
end

-- A caller's recurrence-id as it came from events.list, whose tzid may be any TZID the event
-- defines (Outlook's Windows names), unlike the IANA names writes accept.
local function idProp(value: any): Prop
	local raw = if type(value) == "table" then value.value else value
	local wall, date, offset = parseWhen(if type(raw) == "string" then raw else "")
	assert(wall ~= nil, "recurrence-id must be a date, a date and time, or {value=..., tzid=...} from events.list")
	local params: {[string]: string} = {}
	if date then
		params.value = "DATE"
		return {name = "RECURRENCE-ID", params = params, value = compact(wall :: number, true)}
	elseif offset ~= nil then
		return {name = "RECURRENCE-ID", params = params, value = compact((wall :: number) - offset, false) .. "Z"}
	end
	if type(value) == "table" and value.tzid ~= nil then params.tzid = plain(text(value.tzid, "recurrence-id.tzid"), "recurrence-id.tzid") end
	return {name = "RECURRENCE-ID", params = params, value = compact(wall :: number, false)}
end

-- The occurrence a caller's recurrence-id names: its override, created from the master when the
-- series has no override for it yet. RECURRENCE-ID takes the form of the master's DTSTART.
local function occurrence(operation: string, calendar: Component, value: any, create: boolean): (Component?, Prop)
	local zones = tzTable(calendar)
	local base = master(calendar)
	local wanted = idProp(value)
	local key = occurrenceKey(wanted, zones, UTC)
	assert(key ~= nil, "recurrence-id must be a date or date-time")
	for _, comp in vevents(calendar) do
		local id = prop(comp, "RECURRENCE-ID")
		if id and occurrenceKey(id :: Prop, zones, UTC) == key then return comp, id :: Prop end
	end
	if base == nil then error("this event has no occurrence at that recurrence-id") end
	local startProp = prop(base :: Component, "DTSTART")
	assert(startProp ~= nil, "the event has no DTSTART")
	local startTime = timeOf(startProp :: Prop, zones, UTC) :: Time
	local zone = if startTime.date then UTC else startTime.zone
	-- The occurrence's wall time in the series' zone.
	local wantedTime = timeOf(wanted, zones, zone) :: Time
	local wall = if startTime.date then wantedTime.wall
		elseif startTime.utc then instantOf(wantedTime) else fromUtc(instantOf(wantedTime), zone)
	local starts: {number} = {startTime.wall}
	local rrule = prop(base :: Component, "RRULE")
	if rrule then
		local utcOf = function(w: number): number return if startTime.utc or startTime.date then w else toUtc(w, zone) end
		local ok, found = pcall(expandRule, (rrule :: Prop).value, startTime.wall, wall - DAY, wall + DAY, 50, utcOf)
		if ok then starts = found :: {number} end
	end
	for _, p in (base :: Component).props do
		if p.name == "RDATE" then
			for _, raw in values(p) do
				local t = timeOf({name = p.name, params = p.params, value = string.match(raw, "^[^/]+") or raw}, zones, zone)
				if t then
					local tt = t :: Time
					table.insert(starts, if startTime.date or tt.date or startTime.utc then tt.wall else fromUtc(instantOf(tt), zone))
				end
			end
		end
	end
	if not table.find(starts, wall) then error("the event has no occurrence at that recurrence-id") end
	local id: Prop = {name = "RECURRENCE-ID", params = table.clone((startProp :: Prop).params),
		value = compact(wall, startTime.date) .. (if startTime.utc then "Z" else "")}
	if not create then return nil, id end
	local copy: Component = {name = "VEVENT", props = {}, comps = {}}
	for _, p in (base :: Component).props do
		if p.name ~= "RRULE" and p.name ~= "RDATE" and p.name ~= "EXDATE" and p.name ~= "DTEND" and p.name ~= "DURATION" then
			table.insert(copy.props, if p.name == "DTSTART" then {name = "DTSTART", params = table.clone(id.params), value = id.value} else copyProp(p))
		end
	end
	table.insert(copy.props, id)
	-- The occurrence keeps the series' length.
	local endProp, durationProp = prop(base :: Component, "DTEND"), prop(base :: Component, "DURATION")
	if durationProp then
		table.insert(copy.props, durationProp :: Prop)
	elseif endProp then
		local endTime = timeOf(endProp :: Prop, zones, zone)
		if endTime then
			local length = if startTime.date then "P" .. math.floor(((endTime :: Time).wall - startTime.wall) / DAY) .. "D"
				else "PT" .. (instantOf(endTime :: Time) - instantOf(startTime)) .. "S"
			table.insert(copy.props, {name = "DURATION", params = {}, value = length})
		end
	end
	for _, sub in (base :: Component).comps do table.insert(copy.comps, copyComponent(sub)) end
	table.insert(calendar.comps, copy)
	return copy, id
end

-- Organizer changes that attendees must see raise SEQUENCE (RFC 5546 §2.1.4).
local SIGNIFICANT = {"dtstart", "dtend", "duration", "rrule", "rdate", "exdate", "location"}

local function bump(comp: Component)
	local sequence = prop(comp, "SEQUENCE")
	assign(comp, {sequence = tostring((tonumber(if sequence then (sequence :: Prop).value else "0") or 0) + 1)}, {}, false)
end

-- Moving a series' start moves its exceptions with it, or they would name no occurrence.
local function shift(calendar: Component, before: Prop, after: Prop)
	local zones = tzTable(calendar)
	local old, new = timeOf(before, zones, UTC), timeOf(after, zones, UTC)
	if old == nil or new == nil then return end
	if (old :: Time).date ~= (new :: Time).date and (#vevents(calendar) > 1 or string.find(icalText(calendar), "\nEXDATE", 1, true)) then
		error("a recurring event with exceptions cannot change between all-day and timed: delete it and create it again")
	end
	local sameZone = before.params.tzid == after.params.tzid and (old :: Time).date == (new :: Time).date and (old :: Time).utc == (new :: Time).utc
	local delta = if sameZone then (new :: Time).wall - (old :: Time).wall else instantOf(new :: Time) - instantOf(old :: Time)
	if delta == 0 then return end
	local function moved(p: Prop, raw: string): string
		local t = timeOf({name = p.name, params = p.params, value = raw}, zones, UTC)
		if t == nil then return raw end
		local tt = t :: Time
		if tt.date then return compact(tt.wall + delta - delta % DAY, true) end
		-- A UTC exception moves with the series' wall time, so it stays on its occurrence across DST.
		local zone = (old :: Time).zone
		if tt.utc then
			local moved = if sameZone and not (old :: Time).utc then toUtc(fromUtc(tt.wall, zone) + delta, zone) else tt.wall + delta
			return compact(moved, false) .. "Z"
		end
		return compact(if sameZone then tt.wall + delta else fromUtc(instantOf(tt) + delta, tt.zone), false)
	end
	for _, comp in vevents(calendar) do
		for _, p in comp.props do
			if (p.name == "EXDATE" and prop(comp, "RECURRENCE-ID") == nil) or p.name == "RECURRENCE-ID" then
				local items: {string} = {}
				for _, raw in values(p) do table.insert(items, moved(p, raw)) end
				p.value = table.concat(items, ",")
				p.line = nil
			end
		end
	end
end

local EVENT = {
	type = "object", minProperties = 1,
	description = "iCalendar properties by lowercase name; each a value, {value=..., parameter=...}, or an array of them. valarm is an array of alarm objects.",
	properties = {
		summary = {type = "string"}, description = {type = "string"}, location = {type = "string"},
		dtstart = {description = "2026-12-07 (all day), 2026-12-07T08:00:00Z, or {value='2026-12-07T09:00:00', tzid='Europe/Paris'}."},
		dtend = {description = "Exclusive end, in the same form as dtstart."},
		duration = {type = "string", description = "Instead of dtend, such as PT30M or P1D."},
		rrule = {type = "string", description = "Recurrence rule such as FREQ=WEEKLY;BYDAY=MO;COUNT=10."},
		attendee = {type = "array", items = {type = "object", properties = {value = {type = "string", description = "mailto: address."}, cn = {type = "string"}, partstat = {type = "string"}, role = {type = "string"}, rsvp = {type = "string"}}, required = {"value"}}},
		organizer = {type = {"string", "object"}, description = "mailto: address, or {value='mailto:...', cn=...}; defaults to the account when attendees are given."},
		transp = {type = "string", enum = {"OPAQUE", "TRANSPARENT"}},
		status = {type = "string", enum = {"TENTATIVE", "CONFIRMED", "CANCELLED"}},
		categories = {type = "array", items = {type = "string"}},
		valarm = {type = "array", items = {type = "object", properties = {action = {type = "string"}, trigger = {type = {"string", "object"}}, description = {type = "string"}}, required = {"action", "trigger"}}},
		uid = {type = "string", minLength = 1},
	},
}
local SEND = {type = "boolean", default = true, description = "false writes the attendees with SCHEDULE-AGENT=CLIENT, so the server never emails them about this event."}
local RECURRENCE_ID = {description = "The occurrence's recurrence-id from events.list: its original start."}
local ETAG = {type = "string", minLength = 1, description = "The etag from events.list or events.get; the write fails if the event changed since."}

-- Checks an event's properties before any request, as assign would write them.
local function checked(fields: Options, operation: string)
	assert(type(fields) == "table" and next(fields) ~= nil, operation .. " needs an object of iCalendar properties")
	assign({name = "VEVENT", props = {}, comps = {}}, fields, {}, false)
end

if EVENT_WRITES then
	events.help.functions.create = {
		description = "Create an event in a calendar. event needs dtstart and dtend or duration. Returns {href, uid, etag}; etag is absent when the server changed the event as it stored it. Without uid, the uid derives from the calendar and the event, so repeating the same create fails with HTTP 412 instead of adding a duplicate; give a uid for two identical events. With attendees, the account becomes the organizer and the server emails invitations, and later changes, unless sendInvitations=false.",
		inputSchema = {
			type = "object", properties = {calendar = HREF, event = EVENT, sendInvitations = SEND}, required = {"calendar", "event"}, additionalProperties = false,
			examples = ({
				{calendar = EXAMPLE, event = {summary = "Dentist", dtstart = {value = "2026-12-07T09:00:00", tzid = "Europe/Paris"}, dtend = {value = "2026-12-07T10:00:00", tzid = "Europe/Paris"}, location = "12 rue de la Paix",
					valarm = {{action = "DISPLAY", trigger = "-PT30M", description = "Dentist"}}}},
				{calendar = EXAMPLE, event = {summary = "Team sync", dtstart = {value = "2026-12-08T10:00:00", tzid = "America/New_York"}, duration = "PT30M", rrule = "FREQ=WEEKLY;BYDAY=TU",
					attendee = {{value = "mailto:bob@example.com", cn = "Bob"}}}, sendInvitations = false},
				{calendar = EXAMPLE, event = {summary = "Offsite", dtstart = "2026-12-14", dtend = "2026-12-16", transp = "TRANSPARENT"}},
			} :: {any}),
		},
		annotations = WRITE,
	}
	function events.create(opts: Options): Options
		local args = options(opts, "events.create", {"calendar", "event", "sendInvitations"})
		local send = sendOption(args.sendInvitations)
		local fields = table.clone(args.event or {})
		assert(fields.dtstart ~= nil and (fields.dtend ~= nil or fields.duration ~= nil), "event needs dtstart and dtend or duration")
		assert(fields["recurrence-id"] == nil, "a new event has no recurrence-id")
		local uid: any = fields.uid
		fields.uid = nil
		if uid ~= nil then plain(text(uid, "uid"), "uid") end
		checked(fields, "events.create")
		local account = discover("events.create")
		local calendar = chosen("events.create", account, text(args.calendar, "calendar"))[1]
		if fields.attendee ~= nil and fields.organizer == nil then
			assert(account.addresses[1], SERVICE .. " names no address for this account: give organizer with the attendees")
			fields.organizer = "mailto:" .. account.addresses[1]
		end
		local tzids: {[string]: number} = {}
		local vevent: Component = {name = "VEVENT", props = {}, comps = {}}
		assign(vevent, fields, tzids, false)
		if uid == nil then uid = sha.sha256(calendar.href .. "\n" .. icalText(vevent)) end
		table.insert(vevent.props, 1, {name = "UID", params = {}, value = uid :: string})
		table.insert(vevent.props, 2, {name = "DTSTAMP", params = {}, value = now() or compact(0, false) .. "Z"})
		if not send then
			for _, p in vevent.props do if p.name == "ATTENDEE" then setParam(p, "schedule-agent", "CLIENT") end end
		end
		local vcalendar: Component = {name = "VCALENDAR", props = {
			{name = "VERSION", params = {}, value = "2.0"}, {name = "PRODID", params = {}, value = "-//Houston//CalDAV//EN"},
		}, comps = {vevent}}
		timezones(vcalendar, tzids)
		local href = calendar.href .. string.sub(sha.sha256(uid :: string), 1, 32) .. ".ics"
		local response = put("events.create", href, vcalendar, {["If-None-Match"] = {"*"}})
		return {href = href, uid = uid, etag = strong(response)}
	end

	events.help.functions.update = {
		description = "Change an event: set replaces the named properties (or valarm), remove deletes them; setting dtend drops duration and the reverse. With recurrence-id, only that occurrence changes. Without etag the event is read first and written only if unchanged since. The organizer may change anything, and SEQUENCE rises when the time, recurrence or location changes, so attendees' calendars follow; moving a recurring event's dtstart moves its exceptions too. When the server schedules the event, it emails the attendees about the change; an event created with sendInvitations=false stays silent. An attendee may change only alarms and transp: use events.respond to answer. Returns {href, etag}.",
		inputSchema = {
			type = "object",
			properties = {href = HREF, etag = ETAG, set = EVENT, remove = {type = "array", items = {type = "string"}, minItems = 1}, ["recurrence-id"] = RECURRENCE_ID},
			required = {"href"}, additionalProperties = false,
			examples = ({
				{href = EVENT_HREF, set = {summary = "Dentist (moved)", dtstart = {value = "2026-12-07T11:00:00", tzid = "Europe/Paris"}, dtend = {value = "2026-12-07T12:00:00", tzid = "Europe/Paris"}}},
				{href = EVENT_HREF, ["recurrence-id"] = {value = "2026-12-08T10:00:00", tzid = "America/New_York"}, set = {location = "Room 2"}, remove = {"description"}},
			} :: {any}),
		},
		annotations = WRITE,
	}
	function events.update(opts: Options): Options
		local args = options(opts, "events.update", {"href", "etag", "set", "remove", "recurrence-id"})
		local set: Options = args.set or {}
		assert(type(set) == "table", "set must be an object of iCalendar properties")
		local remove: {string} = args.remove or {}
		assert(type(remove) == "table", "remove must be an array of property names")
		assert(next(set) ~= nil or #remove > 0, "events.update needs set or remove")
		local removing: Options = {}
		for _, key in remove do
			assert(type(key) == "string" and set[key] == nil, "remove names properties that set does not")
			removing[key] = true
		end
		for _, key in {"uid", "recurrence-id"} do assert(set[key] == nil and removing[key] == nil, key .. " cannot change") end
		if next(set) ~= nil then checked(set, "events.update") end
		local account = discover("events.update")
		local href, _, vcalendar, etag = fetch("events.update", account, args.href, args.etag)
		local base = master(vcalendar) or vevents(vcalendar)[1]
		assert(base ~= nil, "the event has no VEVENT")
		local organizer = organizes(base :: Component, account.addresses)
		if not organizer then
			for key in set do assert(key == "valarm" or key == "transp", "only the organizer may change " .. key .. "; use events.respond to answer an invitation") end
			for key in removing do assert(key == "valarm" or key == "transp", "only the organizer may change " .. key) end
		end
		local target = base :: Component
		if args["recurrence-id"] ~= nil then target = (occurrence("events.update", vcalendar, args["recurrence-id"], true)) :: Component end
		-- Attendees of an event created without invitations stay that way, or the server would
		-- start emailing them (RFC 6638 §3.2.1.2).
		local silent = organizer and set.attendee ~= nil and prop(target, "ATTENDEE") ~= nil and not scheduled(vcalendar)
		local before = prop(target, "DTSTART")
		local tzids: {[string]: number} = {}
		assign(target, set, tzids, false)
		assign(target, removing, tzids, true)
		if silent then
			for _, p in target.props do if p.name == "ATTENDEE" then setParam(p, "schedule-agent", "CLIENT") end end
		end
		if before and set.dtstart ~= nil and args["recurrence-id"] == nil and prop(target, "DTSTART") then
			shift(vcalendar, before :: Prop, prop(target, "DTSTART") :: Prop)
		end
		if organizer then
			for _, key in SIGNIFICANT do
				if set[key] ~= nil or removing[key] then bump(target); break end
			end
		end
		stamp(target, {"DTSTAMP", "LAST-MODIFIED"})
		timezones(vcalendar, tzids)
		local response = put("events.update", href, vcalendar, ifMatch(etag))
		return {href = href, etag = strong(response)}
	end

	events.help.functions.delete = {
		description = "Delete an event, or with recurrence-id one occurrence of a recurring event. For an event the server schedules, it emails the attendees, or declines to the organizer of an invitation. sendInvitations=false deletes an invitation without telling its organizer; an organizer cannot delete a scheduled event silently (RFC 6638), so that combination is refused. Returns {success=true}.",
		inputSchema = {
			type = "object", properties = {href = HREF, etag = ETAG, ["recurrence-id"] = RECURRENCE_ID, sendInvitations = {type = "boolean", default = true, description = "false deletes an invitation without telling its organizer."}},
			required = {"href"}, additionalProperties = false,
			examples = ({{href = EVENT_HREF}, {href = EVENT_HREF, ["recurrence-id"] = {value = "2026-12-15T10:00:00", tzid = "America/New_York"}}} :: {any}),
		},
		annotations = DESTRUCTIVE,
	}
	function events.delete(opts: Options): Options
		local args = options(opts, "events.delete", {"href", "etag", "recurrence-id", "sendInvitations"})
		local send = sendOption(args.sendInvitations)
		local account = discover("events.delete")
		local href, _, vcalendar, etag = fetch("events.delete", account, args.href, args.etag)
		local base = master(vcalendar) or vevents(vcalendar)[1]
		local organizer = base == nil or organizes(base :: Component, account.addresses)
		if not send and organizer and #account.addresses > 0 and scheduled(vcalendar) then
			error("the server tells this event's attendees about changes, and RFC 6638 has no way to delete it silently: delete it with sendInvitations left on")
		end
		if args["recurrence-id"] ~= nil then
			if not send and not organizer then error("an occurrence of an invitation cannot be deleted without telling its organizer") end
			local override, id = occurrence("events.delete", vcalendar, args["recurrence-id"], false)
			local kept: {Component} = {}
			for _, comp in vcalendar.comps do if comp ~= override then table.insert(kept, comp) end end
			vcalendar.comps = kept
			local series = master(vcalendar)
			if series then
				local params: {[string]: string} = {tzid = id.params.tzid, value = id.params.value}
				table.insert((series :: Component).props, {name = "EXDATE", params = params, value = id.value})
				if organizer then bump(series :: Component) end
				stamp(series :: Component, {"DTSTAMP", "LAST-MODIFIED"})
			end
			if #vevents(vcalendar) > 0 then
				put("events.delete", href, vcalendar, ifMatch(etag))
				return {success = true}
			end
		end
		local headers: HttpHeaders = ifMatch(etag)
		-- RFC 6638 §8.1: an attendee's delete tells the organizer unless Schedule-Reply is F.
		if not send then headers["Schedule-Reply"] = {"F"} end
		local response = await(http.request({method = "DELETE", url = href, headers = headers})) :: HttpResponse
		if response.statusCode < 200 or response.statusCode > 204 then fail("events.delete", response, true) end
		response.body:close()
		return {success = true}
	end

	events.help.functions.respond = {
		description = "Answer an invitation: set the account's own PARTSTAT to ACCEPTED, TENTATIVE or DECLINED, for the whole event or, with recurrence-id, one occurrence. A server that schedules the invitation emails the organizer the answer. Fails for events the account organizes or that have no organizer. Returns {href, etag}.",
		inputSchema = {
			type = "object",
			properties = {href = HREF, partstat = {type = "string", enum = {"ACCEPTED", "TENTATIVE", "DECLINED"}}, ["recurrence-id"] = RECURRENCE_ID},
			required = {"href", "partstat"}, additionalProperties = false,
			examples = ({{href = EVENT_HREF, partstat = "ACCEPTED"}, {href = EVENT_HREF, partstat = "DECLINED", ["recurrence-id"] = {value = "2026-12-15T10:00:00", tzid = "America/New_York"}}} :: {any}),
		},
		annotations = WRITE,
	}
	function events.respond(opts: Options): Options
		local args = options(opts, "events.respond", {"href", "partstat", "recurrence-id"})
		local partstat = text(args.partstat, "partstat")
		assert(partstat == "ACCEPTED" or partstat == "TENTATIVE" or partstat == "DECLINED", "partstat must be ACCEPTED, TENTATIVE or DECLINED")
		local account = discover("events.respond")
		local href, _, vcalendar, etag = fetch("events.respond", account, args.href, nil)
		local base = master(vcalendar) or vevents(vcalendar)[1]
		if base == nil or prop(base :: Component, "ORGANIZER") == nil then error("this event is not an invitation: it has no organizer") end
		if organizes(base :: Component, account.addresses) then error("the account organizes this event; use events.update") end
		local targets = vevents(vcalendar)
		if args["recurrence-id"] ~= nil then targets = {(occurrence("events.respond", vcalendar, args["recurrence-id"], true)) :: Component} end
		local answered = false
		for _, comp in targets do
			for _, p in comp.props do
				if p.name == "ATTENDEE" and table.find(account.addresses, address(p.value)) then
					setParam(p, "partstat", partstat)
					answered = true
				end
			end
			stamp(comp, {"DTSTAMP"})
		end
		if not answered then error("the account is not among this event's attendees") end
		local response = put("events.respond", href, vcalendar, ifMatch(etag))
		return {href = href, etag = strong(response)}
	end
end

if CALENDAR_WRITES then
	local COLOR = {type = "string", pattern = "^#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?$", description = "#RRGGBB or #RRGGBBAA."}
	calendars.help.functions.create = {
		description = "Create an event calendar in the account's calendar home. Returns {href}.",
		inputSchema = {
			type = "object",
			properties = {displayname = {type = "string", minLength = 1, maxLength = 200}, ["calendar-color"] = COLOR, ["calendar-description"] = {type = "string"}},
			required = {"displayname"}, additionalProperties = false,
			examples = {{displayname = "Trips"}, {displayname = "Family", ["calendar-color"] = "#2E7D32", ["calendar-description"] = "School and holidays"}},
		},
		annotations = WRITE,
	}
	function calendars.create(opts: Options): Options
		local args = options(opts, "calendars.create", {"displayname", "calendar-color", "calendar-description"})
		local name = plain(text(args.displayname, "displayname"), "displayname")
		local props = {"<D:displayname>" .. escapeXml(name) .. "</D:displayname>"}
		if args["calendar-description"] ~= nil then
			table.insert(props, "<C:calendar-description>" .. escapeXml(plain(text(args["calendar-description"], "calendar-description"), "calendar-description")) .. "</C:calendar-description>")
		end
		if args["calendar-color"] ~= nil then
			local color = text(args["calendar-color"], "calendar-color")
			assert(string.match(color, "^#%x%x%x%x%x%x$") or string.match(color, "^#%x%x%x%x%x%x%x%x$"), "calendar-color must be #RRGGBB or #RRGGBBAA")
			table.insert(props, "<A:calendar-color>" .. string.upper(if #color == 7 then color .. "FF" else color) .. "</A:calendar-color>")
		end
		local account = discover("calendars.create")
		local slug = string.sub(string.gsub(string.gsub(string.lower(name), "[^%w]+", "-"), "^%-*(.-)%-*$", "%1"), 1, 40)
		local href = account.home .. (if slug == "" then "" else slug .. "-") .. string.sub(sha.sha256(name), 1, 8) .. "/"
		local body = [[<?xml version="1.0" encoding="utf-8"?><C:mkcalendar xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav" xmlns:A="http://apple.com/ns/ical/"><D:set><D:prop>]]
			.. table.concat(props) .. [[<C:supported-calendar-component-set><C:comp name="VEVENT"/></C:supported-calendar-component-set></D:prop></D:set></C:mkcalendar>]]
		local response = await(http.request({method = "MKCALENDAR", url = href, body = body,
			headers = {["Content-Type"] = {"application/xml; charset=utf-8"}}})) :: HttpResponse
		if response.statusCode == 405 then
			response.body:close()
			upstream("calendars.create", "a calendar named " .. name .. " already exists", 405)
		end
		if response.statusCode ~= 201 then fail("calendars.create", response, true) end
		response.body:close()
		return {href = href}
	end

	local DEFAULT = [[<?xml version="1.0" encoding="utf-8"?><D:propfind xmlns:D="DAV:" xmlns:C="urn:ietf:params:xml:ns:caldav"><D:prop><C:schedule-default-calendar-URL/></D:prop></D:propfind>]]
	calendars.help.functions.delete = {
		description = "Delete a calendar and every event in it. A calendar someone shares with the account is only removed from the account. The default calendar, where invitations arrive, is refused. Returns {success=true}.",
		inputSchema = {type = "object", properties = {href = HREF}, required = {"href"}, additionalProperties = false, examples = {{href = EXAMPLE}}},
		annotations = DESTRUCTIVE,
	}
	function calendars.delete(opts: Options): Options
		local args = options(opts, "calendars.delete", {"href"})
		local account = discover("calendars.delete")
		local calendar = chosen("calendars.delete", account, text(args.href, "href"))[1]
		if account.inbox then
			-- A server with a scheduling inbox must say which calendar is the default before one is deleted;
			-- one that names none in a readable inbox has none to protect.
			local reply = await(dav("PROPFIND", account.inbox :: string, "0", DEFAULT)) :: HttpResponse
			local found: {Response} = {}
			if reply.statusCode == 207 then
				found = select(2, davReply("calendars.delete", reply))
			else
				local snippet = await(reply.body:readPrefix(4096))
				if reply.statusCode == 403 or reply.statusCode == 404 then
					upstream("calendars.delete", SERVICE .. " would not say which calendar is the default (HTTP " .. reply.statusCode .. "), so none is deleted", reply.statusCode)
				end
				fail("calendars.delete", reply, false, nil, snippet)
			end
			local default = if found[1] then hrefs(found[1].props["schedule-default-calendar-URL"])[1] else nil
			local defaultHref = if default then absolute("calendars.delete", default :: string, account.inbox :: string) else nil
			if defaultHref and samePath(defaultHref, calendar.href) then
				error("this is the account's default calendar, where invitations arrive; it cannot be deleted")
			end
		end
		local response = await(http.request({method = "DELETE", url = calendar.href})) :: HttpResponse
		if response.statusCode < 200 or response.statusCode > 204 then fail("calendars.delete", response, true) end
		response.body:close()
		return {success = true}
	end
end
-- End of the shared request layer.

-- Each calendar namespace follows its own access row. Events need calendars.list for calendar hrefs
-- and sync-tokens, so with Calendars at None and Events on, only that operation stays. The CalDAV
-- layer's root help describes events, so without them it describes only what remains.
local EVENTS = houston.allows("events:read")
local CALENDARS = houston.allows("calendars:read")
if not CALENDARS then
	local summary = "List the account's calendars, to name one in events operations."
	exports.calendars = if EVENTS then {list = exports.calendars.list, help = {text = summary, functions = {list = exports.calendars.help.functions.list}}} else nil
	exports.help.namespaces.calendars = if EVENTS then summary else nil
end
if not EVENTS then
	exports.events = nil
	exports.help.namespaces.events = nil
	exports.help.text = if CALENDARS then ABOUT .. [[ Operations take one options object and return completed values: use them
directly, without await. Calendars are named by href, the https URL calendars.list returns, and keep
their WebDAV property names (displayname, calendar-color, sync-token, current-user-privilege-set).
Limits: 64 calendars per list and a 2 MiB reply per request. Errors report the server's HTTP status
and WebDAV precondition; 429 and transient server errors on reads are retryable.]]
		else "iCloud for the connected Apple Account. This connection serves only iCloud Mail, in the mail namespace."
end

-- Mail sends only from the configured iCloud Mail address, which is also the IMAP and SMTP login.
if houston.allows("mail:read") then
	exports.mail = mailNamespace({access = "mail", about = "iCloud Mail for the connected Apple Account.", from = config.mail_address})
	exports.help.namespaces.mail = "Search, read, draft, organize and send iCloud Mail, as the access level allows."
end

return exports
