-- Generated from shared/filesystem/saved.luau; run go run ./tools/filesystemgen.
-- Keep native byte transfers separate from optional external links.
return function(path: string): {path: string, size: number, url: string?}
	local metadata = await(fs.stat(path))
	local link = nil
	if metadata.storageScope ~= "run" and metadata.storageScope ~= "mount" then
		link = await(fs.signedGetUrl(path))
	end
	return {path = path, size = metadata.size, url = link}
end
