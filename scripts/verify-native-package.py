"""Verify HAP entry points and native runtime sections against staged Rust build manifests."""
from pathlib import Path
from zipfile import ZipFile
import argparse
import hashlib
import json
import struct
import re


def sha(data):
    return hashlib.sha256(data).hexdigest()

def native_source_digest(root):
    engine = root / 'engine'
    files = [p for folder in [engine / 'wa-engine/src', engine / 'wa-native/src']
             for p in folder.rglob('*') if p.is_file() and p.suffix in ['.rs', '.cpp', '.h']]
    files += [engine / name for name in ['Cargo.toml', 'Cargo.lock', 'wa-engine/Cargo.toml', 'wa-native/Cargo.toml', 'wa-native/build.rs']]
    files += [p for p in (engine / '.cargo').iterdir() if p.is_file()]
    rows = [f'{p.relative_to(root).as_posix().lower()}:{sha(p.read_bytes())}' for p in files]
    return sha('\n'.join(sorted(rows)).encode('utf-8'))


def runtime_sections(data):
    if data[:6] != b"\x7fELF\x02\x01":
        raise ValueError("Expected little-endian ELF64")
    offset = struct.unpack_from("<Q", data, 40)[0]
    size, count, strings = struct.unpack_from("<HHH", data, 58)
    headers = [struct.unpack_from("<IIQQQQIIQQ", data, offset + index * size) for index in range(count)]
    table = headers[strings]
    names = data[table[4]:table[4] + table[5]]
    result = {}
    for header in headers:
        if header[2] & 2 == 0:  # Only SHF_ALLOC: bytes used by the runtime loader.
            continue
        name = names[header[0]:].split(b"\0", 1)[0].decode("utf-8")
        payload = b"" if header[1] == 8 else data[header[4]:header[4] + header[5]]  # SHT_NOBITS
        result[name] = {"type": header[1], "flags": header[2], "address": header[3],
                        "size": header[5], "sha256": sha(payload)}
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("hap", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    root = Path(__file__).resolve().parent.parent
    contract = (root / "engine/wa-engine/src/lib.rs").read_text(encoding="utf-8")
    abi_match = re.search(r"pub const BRIDGE_ABI_VERSION:\s*u32\s*=\s*(\d+)", contract)
    assert abi_match, "Native bridge contract version missing"
    bridge_abi = int(abi_match.group(1))
    hap = args.hap.resolve(strict=True)
    report = {"hap": str(hap), "hapSha256": sha(hap.read_bytes()), "bytes": hap.stat().st_size, "native": []}
    with ZipFile(hap) as archive:
        metadata = json.loads(archive.read("module.json"))
        abilities = [item["name"] for item in metadata["module"].get("abilities", [])]
        assert abilities == ["EntryAbility"], "Unexpected or preview ability packaged"
        report["abilities"] = abilities
        architectures = {'arm64-v8a': 183, 'x86_64': 62}
        packaged_architectures = sorted({Path(name).parts[1] for name in archive.namelist()
                                         if re.fullmatch(r'libs/[^/]+/libwa_native\.so', name)})
        assert packaged_architectures, "Wharmony native library missing"
        assert set(packaged_architectures) <= architectures.keys(), "Unsupported native library packaged"
        for architecture in packaged_architectures:
            machine = architectures[architecture]
            source = (root / "engine/wa-native/package/libs" / architecture / "libwa_native.so").read_bytes()
            packaged = archive.read(f"libs/{architecture}/libwa_native.so")
            manifest = json.loads((root / "engine/wa-native/dist" / f"build-manifest-{architecture}.json").read_text(encoding="utf-8-sig"))
            assert sha(source) == manifest["librarySha256"], "Staged native library has changed"
            assert manifest["bridgeAbiVersion"] == bridge_abi
            if bridge_abi >= 7:
                assert manifest.get('sourceSha256') == native_source_digest(root), 'Native artifact does not match the final Rust/C++ sources'
                cpp_source = (root / 'engine/wa-native/package/libs' / architecture / 'libc++_shared.so').read_bytes()
                cpp_packaged = archive.read(f'libs/{architecture}/libc++_shared.so')
                assert sha(cpp_source) == manifest.get('cppRuntimeSha256'), 'C++ runtime manifest mismatch'
                assert runtime_sections(cpp_source) == runtime_sections(cpp_packaged), 'Packaged C++ runtime differs from the matching SDK'
            assert manifest["protocolRevision"] == "edaa64b68d0de24bdb6848b98a824a32e276c55c"
            assert struct.unpack_from("<H", packaged, 18)[0] == machine
            before, after = runtime_sections(source), runtime_sections(packaged)
            # Hvigor strips non-runtime ELF metadata. OHOS builds here have no GNU build ID.
            assert before and before == after, "Packaged runtime sections differ from the Rust build"
            report["native"].append({"architecture": architecture, "sourceSha256": sha(source),
                                     "packagedSha256": sha(packaged), "runtimeSectionsMatch": True,
                                     "runtimeSectionCount": len(before), "bridgeAbiVersion": bridge_abi,
                                     "protocolRevision": manifest["protocolRevision"]})
            if bridge_abi >= 7:
                report['native'][-1]['cppRuntimeSectionsMatch'] = True
                report['native'][-1]['cppRuntimeSha256'] = manifest['cppRuntimeSha256']
                report['native'][-1]['rustCppSourceSha256'] = manifest['sourceSha256']
        pattern_name = "resources/base/media/wharmony_wallpaper_pattern.png"
        packaged_pattern = archive.read(pattern_name)
        source_pattern = (root / "entry/src/main" / pattern_name).read_bytes()
        assert packaged_pattern == source_pattern, "Packaged Wharmony pattern differs from source"
        assert all(not Path(name).name.startswith(('wa_wallpaper_', 'wa_chat_doodle', 'whatsapp_doodle'))
                   and Path(name).name != 'official_wallpaper_sources.json' for name in archive.namelist()), \
            "Third-party wallpaper assets must be excluded from the public build"
        report["wallpaperSha256"] = sha(packaged_pattern)
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
