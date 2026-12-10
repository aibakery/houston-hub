return {
	contract = function(m)
		-- Region changes must switch the credential destination, including on an unfinished form.
		for _, region in {"us.posthog.com", "eu.posthog.com", "us.posthog.com"} do
			local draft, err = m.draft(nil, {region = region}, nil, "token")
			assert(draft and not err, tostring(err))
			local visible = {}
			for index, field in draft.ConnectionFields do
				visible[field.name] = index
				if field.name == "us_key_help" or field.name == "eu_key_help" then
					assert(string.find(field.field.content, "https://" .. region .. "/settings/user-api-keys", 1, true), "key creation must open the selected region")
				end
			end
			local selected = if region == "us.posthog.com" then "us_key_help" else "eu_key_help"
			local other = if region == "us.posthog.com" then "eu_key_help" else "us_key_help"
			assert(visible[selected] and not visible[other], "show only the selected region's key instructions")
			assert(visible.region and visible.region_help == visible.region + 1, "region guidance belongs beside its input")
			assert(visible.token and visible[selected] == visible.token + 1, "key guidance belongs beside its input")
			assert(visible.key_permissions, "required read scopes must remain visible")
		end
	end,
}
