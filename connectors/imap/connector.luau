-- Any mailbox reachable over IMAP, through Houston's TLS connection in the configured TLS
-- mode; credentials stay on Houston. The native imap.command validates options, encodes
-- message IDs and decodes MIME, so each operation here forwards one command and documents it.
type Options = {[string]: any}

local function options(value: any): Options
	if value == nil then return {} end
	assert(type(value) == "table", "opts must be an object")
	for key in value do assert(type(key) == "string", "opts must have named fields") end
	return table.clone(value)
end

local function command(name: string, args: Options): any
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

local exports: {[string]: any} = {}
local help: {[string]: string} = {}

-- Access grows from reads to drafts, mailbox organization and finally delivery.
local DRAFTS = houston.allows("sending:draft")
local ORGANIZES = houston.allows("sending:organize")
local SENDS = houston.allows("sending:send")

help.listMailFolders = "listMailFolders() -> {{id, name, parentId?, role?, selectable, specialUse, totalEmails?, unreadEmails?}} sorted by id. id is the full folder name, such as 'INBOX' or 'Archive/2026'; role is inbox, sent, drafts, trash, junk, archive or all. selectable=false identifies containers that cannot be searched. specialUse lists normalized special-use roles reported by the server, including all and flagged for aggregate folders. Counts appear when the server reports them in its folder list."
function exports.listMailFolders(...: any): any
	local input = ...
	assert(select("#", ...) <= 1 and (input == nil or type(input) == "table" and next(input) == nil), "listMailFolders takes no options")
	return command("list", {})
end

help.listMessages = "listMessages({folder?, from?, to?, cc?, subject?, text?, since?, before?, unread?, flagged?, maxResults?, pageToken?}) -> {messages={{id}}, nextPageToken?}. Searches one folder (default INBOX), most recently added first. Filters are combined with AND. Header filters use substring matching; text searches headers and body with server-dependent word matching and case handling. This is not Gmail query syntax. since and before take YYYY-MM-DD and compare the day the server received the message: since includes that day, before excludes it. unread and flagged filter by state when true or false. maxResults is 1 to 500 (default 100). Pass nextPageToken as pageToken, repeating the same folder and filters, until it is absent. IDs only: read them with getMessages in batches of at most 50, or use searchMessages for summaries and account-wide search."
function exports.listMessages(input: any): any
	return command("search", options(input))
end

help.searchMessages = table.concat({
	"searchMessages({folders?, includeJunk?, includeTrash?, filter?, maxResults?, pageToken?}) -> {scope, order, messages, complete, coverage={searched, excluded={{folder, reason}}, failed={{folder, error}}, pending}, nextPageToken?}.",
	"Use this to find mail. Omit folders to search the account's selectable folders, excluding identified junk and trash folders; exclusions are reported. includeJunk and includeTrash opt into those folders. Aggregate folders such as All Mail are included so archived mail is not missed; they may also expose copies from excluded folders. To target folders, pass a nonempty list of exact folder ids or roles, e.g. folders={'inbox','sent'}; explicitly selected folders are searched even when normally excluded. scope is 'account' or 'folders'.",
	"Results contain id, folder, subject, from, to, cc, bcc, replyTo, date, receivedAt, flags, size, messageId and inReplyTo, without bodies or attachments. Reading leaves unread mail unread. Use getMessage/getMessages for selected bodies. maxResults is 1 to 50 (default 25).",
	"order='folderThenNewestAdded': folders are traversed deterministically and messages within each folder have descending UIDs. This is not global received-date, sent-date or relevance order. Copies in different folders have distinct ids and may both appear.",
	"Each page visits at most 5 folders. Repeat the same options with nextPageToken as pageToken until no token remains, even when messages is empty. coverage lists searched, excluded, failed and pending folders. complete=true means no folders remain pending or failed; no token with complete=false means inspect failed folders. Exclusions describe folders not traversed, not a guarantee that their messages are absent from aggregate folders. A partial or failed search cannot establish that an email does not exist. Changes to the selected folder inventory or server UID numbering invalidate the token: restart the search. New mail and flag changes during pagination may also require a fresh search.",
	"filter is an object whose fields combine with AND. all={filters} requires every child, any={filters} requires at least one, and ['not']=filter excludes a child; these may nest. Leaves: from, to, cc, bcc, subject, text (headers and body), body (body only), header={['Header-Name']='value'}, since, before, on, sentSince, sentBefore, sentOn, unread, flagged, answered, draft, deleted, larger, smaller, keyword, notKeyword. Address/text/keyword values are strings; state fields are booleans; larger/smaller are exclusive size bounds in bytes. Dates are YYYY-MM-DD: since is inclusive, before exclusive, on matches one day; sent-prefixed filters use the message Date header, others the server's received date, ignoring time and timezone. Header values match substrings; an empty header value tests header presence. Text matching and non-ASCII case handling depend on the server. Search terms are not parsed as Gmail operators; use any/all for alternatives or separate words. Attachment filenames/content, fuzzy matching and thread-wide matching are not supported.",
	"If a complete search finds no matches, relax uncertain words or dates, use any for alternate senders/subjects, or include junk/trash. For the newest mail by date, narrow the date range and inspect the returned dates; do not infer global recency from result position.",
	"A search reserves 5 mailbox-operation units, or min(number of explicitly requested folders, 5); reservations are not refunded when fewer folders are visited.",
}, " ")
function exports.searchMessages(input: any): any
	return command("searchMessages", options(input))
end

help.getMessages = "getMessages({ids, maxBodyBytes?, bodyFormat?}) -> messages in the order of ids, each {id, folder, flags, date, receivedAt, size, subject, from, to, cc, bcc, replyTo, messageId, inReplyTo, body, bodyTruncated, attachments={{id, filename, mimeType, size, inline, contentId}}}. 1 to 50 IDs, and IDs × maxBodyBytes at most 3.5 MiB; the whole reply, as JSON, must stay under 4 MiB. An attachment's size is as stored on the server, about a third above the file's size for base64. bodyFormat: auto (default) chooses nonblank decoded plain text, then an HTML alternative; text or html selects only that format, preserving whitespace and returning an empty string if missing. Whitespace is ignored only when deciding emptiness. A truncated whitespace prefix is not considered empty. maxBodyBytes caps body (default 32768, at most 1048576; 0 skips bodies for a cheap scan) and bodyTruncated reports a cut. flags are IMAP flags such as \\Seen (read), \\Flagged and \\Answered. Reading never marks a message read."
function exports.getMessages(input: any): any
	return command("fetch", options(input))
end

help.getMessage = "getMessage({id, maxBodyBytes?, bodyFormat?}) -> one message shaped like getMessages."
function exports.getMessage(input: any): any
	local args = options(input)
	local id = args.id
	assert(type(id) == "string" and id ~= "", "id must be a nonempty string")
	assert(args.ids == nil, "getMessage takes one id; use getMessages for several")
	args.id, args.ids = nil, {id}
	return command("fetch", args)[1]
end

help.getAttachment = "getAttachment({messageId, attachmentId, path}) -> {path, url, size, filename?, mimeType}. Saves an attachment (id from a message's attachments) to a session path, decoded; url is a signed Houston download link. Never inline attachment bytes. The download must finish within 20 seconds."
function exports.getAttachment(input: any): any
	local saved = command("download", options(input))
	saved.url = await(fs.signedGetUrl(saved.path))
	return saved
end

local WRITE_NOTE = " A failed or interrupted change may already have applied: check with getMessages or listMessages before repeating it."

if ORGANIZES then
	help.setFlags = "setFlags({ids, add?, remove?}) -> {ids}. Adds and removes flags on 1 to 1000 messages, e.g. add={'\\\\Seen'} marks read, remove={'\\\\Seen'} marks unread, add={'\\\\Flagged'} stars. Keywords such as $Important are allowed when the server accepts them. Fails without changes if an ID no longer exists." .. WRITE_NOTE
	function exports.setFlags(input: any): any
		return command("store", options(input))
	end
end

if ORGANIZES then
	help.moveMessages = "moveMessages({ids, folder}) -> {folder, ids?}. Moves 1 to 1000 messages to a folder id or role (trash, archive, junk...). Messages get new IDs in the destination: ids lists them in input order when the server reports them. Fails without changes if an ID no longer exists." .. WRITE_NOTE
	function exports.moveMessages(input: any): any
		return command("move", options(input))
	end
end

if ORGANIZES then
	help.trashMessages = "trashMessages({ids}) -> {folder, ids?}. Moves messages to the trash folder, like moveMessages with folder='trash'. Nothing is deleted permanently here, but many providers empty their trash automatically after some days." .. WRITE_NOTE
	function exports.trashMessages(input: any): any
		local args = options(input)
		assert(args.folder == nil, "trashMessages always moves to the trash folder")
		args.folder = "trash"
		return command("move", args)
	end
end

if ORGANIZES then
	help.createFolder = "createFolder({name, parent?}) -> {id, name}. Creates name at the top level or inside parent (a folder id or role); name cannot contain the folder separator. Some servers keep every folder inside INBOX: pass parent='INBOX' there."
	function exports.createFolder(input: any): any
		return command("create", options(input))
	end
end

local DRAFT_FIELDS = {"to", "cc", "bcc", "subject", "html", "from", "replyTo", "inReplyTo", "replyAll"}

-- Copies the public draft fields, sends text as body (text is the search filter in imap.command) and flattens
-- attachments into the parallel lists imap.command takes. updateDraft passes the draft it replaces as replace.
local function compose(name: string, input: any, replacing: boolean): Options
	local args = options(input)
	local id = args.id
	args.id = nil
	if replacing then
		assert(type(id) == "string" and id ~= "", "id must be a nonempty string")
	else
		assert(id == nil, name .. " takes no id")
	end
	assert(args.text == nil or type(args.text) == "string", "text must be a string")
	local out: Options = {replace = id, body = args.text}
	args.text = nil
	for _, field in DRAFT_FIELDS do
		out[field], args[field] = args[field], nil
	end
	local files = args.attachments
	args.attachments = nil
	for key in args do error(name .. " has no " .. key .. " option") end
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

local DRAFT_NOTE = "to, cc, bcc and replyTo take an address ('Ana <ana@example.com>') or an array of them; from defaults to the account's address when its username is one. text and/or html give the body. inReplyTo=<id from listMessages or getMessages, not its messageId> makes a reply: to, subject (Re:) and threading headers default from the original; replyAll=true also copies its To and Cc (except you) into cc. attachments={'path' or {path, filename?, mimeType?}} reads session files, at most 20 files and 6 MiB in all, and must finish within 20 seconds. Saved with the \\Draft and \\Seen flags; nothing is ever sent. id is absent when the server can't report it."

if DRAFTS then
	help.createDraft = "createDraft({to?, subject?, text?, html?, cc?, bcc?, replyTo?, from?, attachments?, inReplyTo?, replyAll?}) -> {id?, folder, messageId}. Saves a new draft in the drafts folder for the user to review and send. " .. DRAFT_NOTE .. WRITE_NOTE
	function exports.createDraft(input: any): any
		return command("draft", compose("createDraft", input, false))
	end
end

if DRAFTS then
	help.updateDraft = "updateDraft({id, ...createDraft fields}) -> {id?, folder, messageId}. Replaces a draft (a message flagged \\Draft or in the drafts folder) with a new version built from the given fields, so pass every field to keep. It stays in its conversation (In-Reply-To and References are kept) and keeps its subject when none is given; inReplyTo moves it into that message's conversation instead. Saves the new version in the drafts folder first, then moves the old one to the trash. The draft gets a new id; fields work as in createDraft." .. WRITE_NOTE
	function exports.updateDraft(input: any): any
		return command("draft", compose("updateDraft", input, true))
	end
end

if DRAFTS then
	help.deleteDraft = "deleteDraft({id}) -> {folder, ids?}. Moves a draft to the trash folder, and fails without changes unless the message is flagged \\Draft or in the drafts folder." .. WRITE_NOTE
	function exports.deleteDraft(input: any): any
		local args = options(input)
		local id = args.id
		args.id = nil
		assert(type(id) == "string" and id ~= "" and next(args) == nil, "deleteDraft takes one id and nothing else")
		return command("discard", {ids = {id}})
	end
end

if SENDS then
	help.sendMessage = "sendMessage({to?, subject?, text?, html?, cc?, bcc?, replyTo?, from?, attachments?, inReplyTo?, replyAll?}) -> {sent=true, messageId, sentCopySaved, folder?, warnings?}. Sends a new message or reply through the configured SMTP server. Uses the same composition fields as createDraft; 1 to 100 recipients across To/Cc/Bcc, at most 20 attachments and 6 MiB of attachment bytes, and 10 MiB for the complete MIME message. inReplyTo is an opaque mailbox message id and supplies the original subject, recipient and threading; replyAll also includes its other recipients. Bcc recipients are included in delivery but hidden in the message they receive. Sent copies follow the connection setting. sent=true confirms provider acceptance, not recipient delivery. Warnings report Sent-copy problems after acceptance: never resend to fix them. No automatic retries; after an interrupted send, check the provider before repeating it."
	function exports.sendMessage(input: any): any
		return command("send", compose("sendMessage", input, false))
	end

	help.sendDraft = "sendDraft({id}) -> {sent=true, messageId, sentCopySaved, draftRemoved, folder?, warnings?}. Sends a saved draft, preserving its MIME attachments and threading; it must be flagged \\Draft or in the drafts folder, have exactly one From address and 1 to 100 recipients, and be at most 10 MiB. Moves the draft to Trash only after SMTP acceptance. A warning or draftRemoved=false means the message was sent but mailbox cleanup failed: do not send that draft again. Interrupted sends are ambiguous and must not be automatically retried."
	function exports.sendDraft(input: any): any
		local args = options(input)
		local id = args.id
		args.id = nil
		assert(type(id) == "string" and id ~= "" and next(args) == nil, "sendDraft takes one id and nothing else")
		return command("sendDraft", {ids = {id}})
	end
end

function exports.help(): string
	local names: {string} = {}
	for name in help do table.insert(names, name) end
	table.sort(names)
	local lines = {
		"Email (IMAP/SMTP) for the connected account. Operations take one named options object and return plain data; Read exposes reads, Draft adds draft management, Organize adds message and folder management, and Send adds sending.",
		"Message IDs are opaque strings tied to their folder: keep them as returned. They change when a message moves, and IDs from before a server reset fail clearly instead of matching another message.",
		"Folders are folder ids from listMailFolders or roles (inbox, sent, drafts, trash, junk, archive, all); an exact folder name wins over a role.",
		"Call sequentially rather than in parallel. Mailbox operations and send attempts have separate connection and user budgets. Each send may also access IMAP for reply threading, saved drafts or Sent copies. SMTP uses the configured provider's authenticated server. Never automatically retry an ambiguous send.",
		"Search example: searchMessages({filter={all={{any={{from='alice@example.com'},{from='bob@example.com'}}},{subject='invoice'},{since='2026-11-01'}}}, maxResults=25}).",
		"Paging example: local opts = {filter={text='invoice'}, maxResults=25}; local page = searchMessages(opts); if page.nextPageToken then opts.pageToken = page.nextPageToken; page = searchMessages(opts) end. Inspect each page's messages and coverage. Continue until the token is absent; require page.complete before reporting an exhaustive result.",
		"Read a match: getMessage({id='opaque id returned by searchMessages', maxBodyBytes=32768}). To enumerate IDs in one folder use listMessages, then getMessages in batches of at most 50.",
	}
	for _, name in names do table.insert(lines, help[name]) end
	return table.concat(lines, "\n")
end

return exports
