"""Check the published archive's checksum and compare its tar stream with the build."""

import gzip
import hashlib
import sys
import zlib
from pathlib import Path


def digest(stream):
    checksum = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        checksum.update(chunk)
    return checksum.hexdigest()


def verify(published, rebuilt):
    with published.open("rb") as stream:
        checksum = f"{digest(stream)}  {published.name}\n".encode("ascii")
    with published.with_name(published.name + ".sha256").open("rb") as stream:
        if stream.read(len(checksum) + 1) != checksum:
            raise ValueError("The published checksum does not match the release archive.")

    # Compression headers and levels can change between runner versions.
    # Let the local build bound how much published data we decompress.
    with gzip.open(published, "rb") as original, gzip.open(rebuilt, "rb") as current:
        for chunk in iter(lambda: current.read(1024 * 1024), b""):
            if original.read(len(chunk)) != chunk:
                raise ValueError("The published tar stream differs from the tagged build.")
        if original.read(1):
            raise ValueError("The published tar stream contains additional data.")


if __name__ == "__main__":
    try:
        verify(Path(sys.argv[1]), Path(sys.argv[2]))
    except (EOFError, OSError, ValueError, zlib.error) as error:
        sys.exit(str(error))
