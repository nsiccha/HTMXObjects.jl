# One optional gzip representation per retained vendor/runtime asset. Its
# lifetime is the route closure or world-keyed runtime catalog's lifetime;
# requests never add keys to a global cache. Keep both representations as
# immutable Strings (gzip bytes need not be valid UTF-8).
struct _AssetEncoding
    text::String
    gzip::Base.RefValue{Union{Nothing,String}}
    lock::ReentrantLock
end
_AssetEncoding(text::String) =
    _AssetEncoding(text, Ref{Union{Nothing,String}}(nothing), ReentrantLock())

function _gzip_bytes(req, bytes)
    asset = get(req.context, :htmxo_asset_encoding, nothing)
    if asset isa _AssetEncoding && bytes == codeunits(asset.text)
        encoded = lock(asset.lock) do
            if asset.gzip[] === nothing
                compressed = transcode(CodecZlib.GzipCompressor, codeunits(asset.text))
                # The empty sentinel remembers an incompressible asset too.
                asset.gzip[] = length(compressed) < sizeof(asset.text) ? String(compressed) : ""
            end
            asset.gzip[]::String
        end
        return isempty(encoded) ? nothing : codeunits(encoded)
    end
    # A dynamic response, or middleware changed the asset's bytes. Never
    # retain request-dependent content or apply the old asset's encoding.
    transcode(CodecZlib.GzipCompressor, bytes)
end
