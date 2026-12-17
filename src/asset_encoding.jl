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

# `bytes` in a coding the client admits (`_accepted_codings`), as
# `(coding, encoded)`; `encoded` is `nothing` when it admits none, or when a
# retained asset does not shrink.
function _encoded_bytes(req, bytes, accepted)
    asset = get(req.context, :htmxo_asset_encoding, nothing)
    # A retained asset is compressed once and reused, so gzip's time does not
    # matter for it, and one representation serves every client.
    if accepted.gzip && asset isa _AssetEncoding && bytes == codeunits(asset.text)
        encoded = lock(asset.lock) do
            if asset.gzip[] === nothing
                compressed = transcode(CodecZlib.GzipCompressor, codeunits(asset.text))
                # The empty sentinel remembers an incompressible asset too.
                asset.gzip[] = length(compressed) < sizeof(asset.text) ? String(compressed) : ""
            end
            asset.gzip[]::String
        end
        return "gzip", isempty(encoded) ? nothing : codeunits(encoded)
    end
    # A dynamic response, or middleware changed the asset's bytes. Never
    # retain request-dependent content or apply the old asset's encoding.
    accepted.zstd && return "zstd", _zstd_bytes(bytes)
    accepted.gzip && return "gzip", transcode(CodecZlib.GzipCompressor, bytes)
    return "", nothing
end

# `bytes` as one zstd frame. The one-shot call knows the size, so zstd fits its
# tables to it and records it in the frame.
function _zstd_bytes(bytes)
    out = Vector{UInt8}(undef, CodecZstd.LibZstd.ZSTD_compressBound(length(bytes)))
    written = GC.@preserve bytes out CodecZstd.LibZstd.ZSTD_compress(
        pointer(out), length(out), pointer(bytes), length(bytes), _ZSTD_LEVEL)
    return resize!(out, _zstd_checked(written))
end
