#!/usr/bin/env bash
# One-time setup for scripts/test_linux.sh --native on Apple silicon.
# Only curl on the Mac needs network access once the Rust image is cached.
set -euo pipefail
image=${INGOT_LINUX_IMAGE:-localhost/ingot-linux:rust-1.100.1-llvm22-bookworm}
base=docker.io/library/rust:1.100.1-slim-bookworm
container system status >/dev/null
if container image inspect "$image" >/dev/null 2>&1; then
    echo "Using cached $image"
    exit 0
fi

work=$(mktemp -d)
name=ingot-llvm-$(uuidgen | tr '[:upper:]' '[:lower:]')
trap 'rm -rf "$work"' EXIT
cd "$work"
mkdir mirror

# APT sees a local mirror. It authenticates both repository indices and
# selects dependencies for the actual installed base before we fetch .debs.
deb=https://deb.debian.org/debian
llvm=https://apt.llvm.org/bookworm
fetch=(curl --proto =https -fsSL --retry 3 --max-time 600 --create-dirs)
"${fetch[@]}" https://apt.llvm.org/llvm-snapshot.gpg.key -o mirror/llvm.asc
for index in InRelease main/binary-amd64/Packages.xz; do
    rel=dists/bookworm/$index
    "${fetch[@]}" "$deb/$rel" -o "mirror/debian/$rel"
done
for index in InRelease main/binary-amd64/Packages.gz; do
    rel=dists/llvm-toolchain-bookworm-22/$index
    "${fetch[@]}" "$llvm/$rel" -o "mirror/llvm/$rel"
done

# The LLVM signing key fingerprint is 6084F3CF814B57C1CF12EFD515CF4D18AF4F7421.
# Keep that key scoped to the LLVM repository. APT rechecks signatures and
# package digests in the fresh installation VM before running package scripts.
install_llvm() {
    COPYFILE_DISABLE=1 tar --no-xattrs -C mirror -cf - . |
        container run --platform linux/amd64 --rosetta --network none -i "$@" "$base" bash -ec '
            mkdir /mirror
            cd /mirror
            tar -xf -
            # curl may have created private directories. APT drops privileges
            # to _apt when reading the local package repository.
            chmod -R a+rX /mirror
            echo "8b2a587ffd672c4687e7581dad4b2f6c1bb2ad6b480cd9771ba2ff48e0b8c75d  llvm.asc" | sha256sum -c - >&2
            cat >local.list <<LIST
deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] file:/mirror/debian bookworm main
deb [signed-by=/mirror/llvm.asc] file:/mirror/llvm llvm-toolchain-bookworm-22 main
LIST
            apt=(apt-get -o Dir::Etc::sourcelist=/mirror/local.list -o Dir::Etc::sourceparts=-
                -o Acquire::Languages=none -o Acquire::By-Hash=false -o APT::Update::Error-Mode=any)
            "${apt[@]}" update >&2
            args=(install --no-install-recommends -y clang-22 llvm-22)
            if [[ ! -d llvm/pool ]]; then
                "${apt[@]}" --print-uris "${args[@]}"
                exit
            fi
            "${apt[@]}" "${args[@]}"
            clang-22 --version
            llvm-dwarfdump-22 --version
            cd /
            rm -rf /mirror /var/lib/apt/lists/*
        '
}

install_llvm --rm >uris
requests=()
while read -r uri rest; do
    case $uri in
        "'file:/mirror/debian/pool/"*) origin=$deb ;;
        "'file:/mirror/llvm/pool/"*) origin=$llvm ;;
        *) continue ;;
    esac
    # APT escapes plus and tilde in filenames in --print-uris output.
    file=${uri#*file:/mirror/}
    file=${file%\'}
    file=${file//%2b/+}
    file=${file//%7e/\~}
    [[ $file != *..* && $file == *.deb ]]
    requests+=("$origin/${file#*/}" -o "mirror/$file")
done <uris
"${fetch[@]}" --fail-early --parallel --parallel-max 5 "${requests[@]}"
trap 'container delete "$name" >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
install_llvm --name "$name" --memory 4G
container commit "$name" "$image"
