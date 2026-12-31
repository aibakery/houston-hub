local savedFile = require("lib/filesystem/saved.luau")
-- Any mailbox reachable over IMAP, through Houston's TLS connection in the configured TLS
-- mode; credentials stay on Houston.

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

return mailNamespace({access = "sending", about = "Email (IMAP/SMTP) for the connected account."})
