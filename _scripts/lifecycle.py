import json
import sys
import tarfile
import tomllib


def read_descriptor(archive_path):
    with tarfile.open(archive_path, "r:gz") as archive:
        for member in archive:
            name = member.name[2:] if member.name.startswith("./") else member.name
            if name != "lifecycle.toml":
                continue
            descriptor = archive.extractfile(member)
            if descriptor is None:
                break
            with descriptor:
                return tomllib.load(descriptor)
    raise ValueError(f"{archive_path} does not contain lifecycle.toml")


def metadata_lines(archive_path):
    descriptor = read_descriptor(archive_path)
    version = descriptor["lifecycle"]["version"]
    apis = descriptor["apis"]
    legacy = {
        "lifecycle": {"version": version},
        "api": {
            "buildpack": apis["buildpack"]["supported"][0],
            "platform": apis["platform"]["supported"][0],
        },
    }
    return (
        version,
        json.dumps(apis, separators=(",", ":")),
        json.dumps(legacy, separators=(",", ":")),
    )


def metadata():
    for line in metadata_lines(sys.argv[2]):
        print(line)


if __name__ == "__main__":
    if len(sys.argv) != 3 or sys.argv[1] != "metadata":
        raise SystemExit(f"usage: {sys.argv[0]} metadata <lifecycle.tgz>")
    metadata()
