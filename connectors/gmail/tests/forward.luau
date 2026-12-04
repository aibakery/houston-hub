-- Forwarding quotes a message below the caller's note and carries its attachments.
-- Splits a MIME entity into its header block and body.
local function entity(mime)
	local head, body = string.match(mime, "^(.-)\r\n\r\n(.*)$")
	return head, body
end
-- Returns the parts of a multipart body with the given boundary.
local function parts(body, boundary)
	local out = {}
	local delimiter = "--" .. boundary
	local rest = string.sub(body, string.find(body, delimiter, 1, true) + #delimiter + 2)
	while true do
		local stop = string.find(rest, "\r\n" .. delimiter, 1, true)
		table.insert(out, string.sub(rest, 1, stop - 1))
		rest = string.sub(rest, stop + 2 + #delimiter)
		if string.sub(rest, 1, 2) == "--" then return out end
		rest = string.sub(rest, 3)
	end
end
-- Returns the JSON metadata and the MIME message of a Gmail multipart upload.
local function uploaded(req)
	local sections = parts(req.body, "=_houston_upload")
	return json.decode(select(2, entity(sections[1]))), select(2, entity(sections[2]))
end
local function encoded(value)
	return base64.encode(value, {url = true, pad = false})
end
return {
	scenario = {publisher = {client_id = "fixture-client", client_secret = "fixture-private-secret"}, config = {}, auth_method = "oauth", auth_config = {}},
	access = {messages = "read", drafts = "manage", sending = "send"},
	configure = function()
		requests, responses = {}, {}
		fs = fixture.files()
		http = {request = function(req)
			table.insert(requests, req)
			assert(#responses > 0, "unexpected request: " .. req.url)
			local response = table.remove(responses, 1)
			return fixture.operation({statusCode = 200, headers = {}, body = fixture.reader(response)})
		end}
	end,
	run = function(c)
		local API = "https://gmail.googleapis.com/gmail/v1/users/me"
		local UPLOAD = "https://gmail.googleapis.com/upload/gmail/v1/users/me"
		local ABOVE = "---------- Forwarded message ---------"

		-- An HTML message with a file and an inline image, forwarded with a plain note: one HTML
		-- body, the note first, then Gmail's forwarded lines and the original; both attachments go.
		local html = '<p>Hello &amp; welcome <img src="cid:logo1"></p>'
		local original = {id = "o1", threadId = "t9", payload = {mimeType = "multipart/mixed", headers = {
			{name = "From", value = "Ana <ana@example.com>"}, {name = "To", value = "me@example.com"}, {name = "Cc", value = "cy@example.com"},
			{name = "Subject", value = "Plans"}, {name = "Date", value = "Tue, 13 Oct 2026 09:00:00 +0200"}, {name = "Message-ID", value = "<o1@example.com>"},
		}, parts = {
			{mimeType = "multipart/alternative", parts = {
				{mimeType = "text/plain", body = {data = encoded("Hello & welcome")}},
				{mimeType = "text/html", body = {data = encoded(html)}},
			}},
			{mimeType = "application/pdf", filename = "plan.pdf", headers = {{name = "Content-Disposition", value = 'attachment; filename="plan.pdf"'}}, body = {attachmentId = "A1", size = 7}},
			{mimeType = "image/png", filename = "logo.png", headers = {{name = "Content-ID", value = "<logo1>"}, {name = "Content-Disposition", value = "inline"}}, body = {attachmentId = "A2", size = 3}},
		}}}
		responses = {json.encode(original), json.encode({size = 7, data = encoded("PDFDATA")}), json.encode({size = 3, data = encoded("PNG")}), '{"id":"s1","threadId":"t20","labelIds":["SENT"]}'}
		assert(c.sendMessage({forward = "o1", to = "bo@example.com", text = "FYI <see below>\nThanks"}).id == "s1")
		assert(#requests == 4 and requests[1].url == API .. "/messages/o1?format=full" and requests[2].url == API .. "/messages/o1/attachments/A1" and requests[3].url == API .. "/messages/o1/attachments/A2", requests[2].url)
		assert(requests[4].method == "POST" and requests[4].url == UPLOAD .. "/messages/send?uploadType=multipart")
		local metadata, mime = uploaded(requests[4])
		assert(json.encode(metadata) == "{}", "a forward starts a new conversation")
		local head, content = entity(mime)
		assert(string.find(head, "To: bo@example.com\r\n", 1, true) and string.find(head, "Subject: Fwd: Plans\r\n", 1, true))
		assert(not string.find(head, "In-Reply-To", 1, true) and not string.find(head, "References", 1, true) and not string.find(head, "Cc:", 1, true), head)
		local mixed = parts(content, "=_houston_mixed")
		assert(#mixed == 3)
		local bodyHead, body = entity(mixed[1])
		body = base64.decode(body)
		assert(string.find(bodyHead, "text/html; charset=UTF-8", 1, true))
		local note, forwardedAt, originalAt = string.find(body, "FYI &lt;see below&gt;<br>\nThanks", 1, true), string.find(body, ABOVE, 1, true), string.find(body, html, 1, true)
		assert(note == 1 and forwardedAt and originalAt and forwardedAt < originalAt, body)
		for _, line in {"From: Ana &lt;ana@example.com&gt;", "Date: Tue, 13 Oct 2026 09:00:00 +0200", "Subject: Plans", "To: me@example.com", "Cc: cy@example.com"} do
			assert(string.find(body, line, 1, true), "missing " .. line .. " in " .. body)
		end
		local fileHead, fileBody = entity(mixed[2])
		assert(string.find(fileHead, "Content-Type: application/pdf", 1, true) and string.find(fileHead, 'Content-Disposition: attachment; filename="plan.pdf"', 1, true) and base64.decode(fileBody) == "PDFDATA", fileHead)
		local imageHead, imageBody = entity(mixed[3])
		assert(string.find(imageHead, "Content-Type: image/png", 1, true) and string.find(imageHead, 'Content-Disposition: inline; filename="logo.png"', 1, true), imageHead)
		assert(string.find(imageHead, "Content-ID: <logo1>\r\n", 1, true) and base64.decode(imageBody) == "PNG", imageHead)

		-- A plain message forwarded without a note, as a draft: plain text, and a subject that
		-- already says it is a forward is kept as it is.
		local plain = {id = "o2", threadId = "t3", payload = {mimeType = "text/plain", headers = {{name = "From", value = "bo@example.com"}, {name = "Subject", value = "FW: Old news"}},
			body = {data = encoded("Line one\nLine two")}}}
		responses = {json.encode(plain), '{"id":"d1","message":{"id":"m1"}}'}
		assert(c.createDraft({forward = "o2", to = "ana@example.com"}).id == "d1")
		assert(requests[#requests].url == UPLOAD .. "/drafts?uploadType=multipart")
		metadata, mime = uploaded(requests[#requests])
		head, content = entity(mime)
		assert(metadata.message.threadId == nil and string.find(head, "Subject: FW: Old news\r\n", 1, true) and string.find(head, "Content-Type: text/plain; charset=UTF-8", 1, true), head)
		assert(base64.decode(content) == "\n\n" .. ABOVE .. "\nFrom: bo@example.com\nSubject: FW: Old news\n\nLine one\nLine two", base64.decode(content))

		-- An HTML note above a plain message: HTML, with the original's text escaped. A subject and
		-- files of the caller's own are kept.
		local file = fs.open("files/notes.txt", "w")
		file:write("notes")
		await(file:close())
		plain.payload.body.data = encoded("a < b\nnext")
		responses = {json.encode(plain), '{"id":"s2"}'}
		c.sendMessage({forward = "o2", to = "ana@example.com", html = "<b>Look</b>", subject = "Read this", attachments = {"files/notes.txt"}})
		head, content = entity(select(2, uploaded(requests[#requests])))
		mixed = parts(content, "=_houston_mixed")
		body = base64.decode(select(2, entity(mixed[1])))
		assert(string.find(head, "Subject: Read this\r\n", 1, true) and #mixed == 2 and base64.decode(select(2, entity(mixed[2]))) == "notes")
		assert(string.find(body, "<b>Look</b>", 1, true) == 1 and string.find(body, "a &lt; b<br>\nnext", 1, true), body)

		-- A message too large to pass through Houston is refused once its size is known, before
		-- any attachment is fetched.
		original.payload.parts[2].body.size = 5 * 1024 * 1024
		responses = {json.encode(original)}
		local before = #requests
		local ok, err = pcall(c.sendMessage, {forward = "o1", to = "bo@example.com"})
		assert(not ok and string.find(tostring(err), "at most 5 MiB", 1, true) and string.find(tostring(err), "Forward it from Gmail", 1, true), tostring(err))
		assert(#requests == before + 1 and #responses == 0, "attachments of a message too large to forward were fetched")

		-- The caller's own files count toward that limit.
		original.payload.parts[2].body.size = 4 * 1024 * 1024
		local big = fs.open("files/big.bin", "w")
		big:write(string.rep("x", 2 * 1024 * 1024))
		await(big:close())
		responses = {json.encode(original)}
		before = #requests
		ok, err = pcall(c.sendMessage, {forward = "o1", to = "bo@example.com", attachments = {{path = "files/big.bin"}}})
		assert(not ok and string.find(tostring(err), "at most 5 MiB", 1, true) and #requests == before + 1 and #responses == 0, tostring(err))

		-- An attached email goes as one file and is not read as the message's own body.
		local nested = {id = "o3", payload = {mimeType = "multipart/mixed", headers = {{name = "Subject", value = "Old thread"}}, parts = {
			{mimeType = "text/plain", body = {data = encoded("Outer text")}},
			{mimeType = "message/rfc822", filename = "old.eml", body = {attachmentId = "A3", size = 7},
				parts = {{mimeType = "text/html", body = {data = encoded("<p>Inner</p>")}}}},
		}}}
		responses = {json.encode(nested), json.encode({size = 7, data = encoded("EMLDATA")}), '{"id":"s3"}'}
		c.sendMessage({forward = "o3", to = "bo@example.com"})
		assert(requests[#requests - 1].url == API .. "/messages/o3/attachments/A3", requests[#requests - 1].url)
		mixed = parts(select(2, entity(select(2, uploaded(requests[#requests])))), "=_houston_mixed")
		bodyHead, body = entity(mixed[1])
		body = base64.decode(body)
		assert(string.find(bodyHead, "text/plain", 1, true) and string.sub(body, -10) == "Outer text" and not string.find(body, "Inner", 1, true), body)
		fileHead, fileBody = entity(mixed[2])
		assert(string.find(fileHead, "Content-Type: message/rfc822", 1, true) and string.find(fileHead, 'filename="old.eml"', 1, true) and base64.decode(fileBody) == "EMLDATA", fileHead)

		-- An HTML original that is a whole document gives only its body, so its head and styles
		-- never reach the note above it.
		local page = '<!DOCTYPE html><html><head><style>p{display:none}</style></head><BODY class="x"><p>Hi</p></BODY></html>'
		local document = {id = "o4", payload = {mimeType = "text/html", headers = {{name = "Subject", value = "News"}}, body = {data = encoded(page)}}}
		responses = {json.encode(document), '{"id":"s4"}'}
		c.sendMessage({forward = "o4", to = "bo@example.com", text = "Note"})
		body = base64.decode(select(2, entity(select(2, uploaded(requests[#requests])))))
		assert(string.find(body, "Note", 1, true) == 1 and string.find(body, "<p>Hi</p></div>", 1, true), body)
		assert(not string.find(body, "<style", 1, true) and not string.find(body, "DOCTYPE", 1, true) and not string.find(string.lower(body), "</body", 1, true), body)

		-- A body Gmail stores as an attachment is not fetched once the sizes show the forward is too large.
		document.payload.body = {attachmentId = "B1", size = 6 * 1024 * 1024}
		responses = {json.encode(document)}
		before = #requests
		ok, err = pcall(c.sendMessage, {forward = "o4", to = "bo@example.com"})
		assert(not ok and string.find(tostring(err), "at most 5 MiB", 1, true) and #requests == before + 1 and #responses == 0, tostring(err))

		-- A draft updated into a forward leaves its conversation: the draft's thread is never read.
		responses = {json.encode(plain), '{"id":"d1","message":{"id":"m1"}}'}
		before = #requests
		assert(c.updateDraft({id = "d1", forward = "o2", to = "ana@example.com"}).id == "d1")
		assert(#requests == before + 2 and requests[before + 2].method == "PUT" and requests[before + 2].url == UPLOAD .. "/drafts/d1?uploadType=multipart", requests[#requests].url)
		metadata, mime = uploaded(requests[before + 2])
		assert(metadata.message.threadId == nil and not string.find(mime, "In-Reply-To", 1, true) and not string.find(mime, "References", 1, true), json.encode(metadata))

		-- Invalid forwards never reach Google.
		before = #requests
		for _, args in {
			{forward = "o1"}, {forward = "o1", to = "bo@example.com", inReplyTo = "o2"}, {forward = "o1", to = "bo@example.com", text = "a", html = "<p>a</p>"},
			{forward = "o1", to = "bo@example.com", replyAll = true},
			{forward = "o/1", to = "bo@example.com"}, {forward = "..", to = "bo@example.com"}, {forward = "", to = "bo@example.com"}, {forward = 5, to = "bo@example.com"},
		} do
			assert(not pcall(c.sendMessage, args), "accepted " .. json.encode(args))
			assert(not pcall(c.createDraft, args), "accepted " .. json.encode(args))
		end
		assert(#requests == before and #responses == 0, "an invalid forward reached Google")
	end,
}
