#!/bin/bash -Eeu

# Appends one test framework to the test_frameworks list the base image
# wrote in /versions.json, keeping any entry an earlier image added. Stops
# the build if the list is not found, rather than record nothing.
add_test_framework()
{
  local -r name="${1}"
  local -r version="${2}"
  local -r entry="{\"name\": \"${name}\", \"version\": \"${version}\"}"
  if grep --quiet '"test_frameworks": \[\]' /versions.json; then
    sed -i "s|\"test_frameworks\": \[\]|\"test_frameworks\": [${entry}]|" /versions.json
  else
    sed -i "/\"test_frameworks\": \[/s|}\]|}, ${entry}]|" /versions.json
  fi
  if ! grep --quiet --fixed-strings "${entry}" /versions.json; then
    echo "Could not add ${name} to /versions.json" >&2
    cat /versions.json >&2
    exit 1
  fi
}

apt-get update
apt-get install --yes ca-certificates cmake curl git

# Install the newest GoogleTest release, resolved here at build time so a
# rebuild picks up the next release by itself. The newest is the highest
# vX.Y.Z tag, not GitHub's releases/latest, which names whichever release
# was published last, so a patch to an older line would win. git reads the
# tags without the API, which rate limits by IP.
readonly GTEST_TAG=$(git ls-remote --tags --refs https://github.com/google/googletest.git \
  | sed --quiet 's|.*refs/tags/\(v[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)$|\1|p' \
  | sort --version-sort \
  | tail -n 1)

# An empty tag means the tags could not be read or have changed shape,
# not that GoogleTest stopped releasing, so stop rather than install nothing.
if [ -z "${GTEST_TAG}" ]; then
  echo 'Found no GoogleTest vX.Y.Z tag at github.com/google/googletest' >&2
  exit 1
fi

cd /usr/src
curl --silent --fail --location \
  "https://github.com/google/googletest/archive/refs/tags/${GTEST_TAG}.tar.gz" \
  | tar --extract --gzip
cd "googletest-${GTEST_TAG#v}"

# The libraries are static archives, and the start-point links -lgtest before
# -lgtest_main. A kata with no tests then pulls nothing from libgtest, so
# gtest_main's call to testing::UnitTest::Run() is left undefined and the
# build fails. That link failure is what turns a kata with no tests amber.
# Compile the archives as PIC so a kata can link a position-independent
# executable even when the compiler does not default to PIE.
cmake -S . -B build -DCMAKE_POSITION_INDEPENDENT_CODE=ON
cmake --build build
cmake --install build --prefix /usr

# Link and run a PIE with the installed libraries in the start-point's order.
clang++ -fPIE -pie -x c++ - -lgtest -lgtest_main -pthread -o build/pie-test <<'CPP'
#include <gtest/gtest.h>
TEST(Kata, Runs) { SUCCEED(); }
CPP
./build/pie-test

cd /usr/src
rm -rf "googletest-${GTEST_TAG#v}"
apt-get remove --yes cmake

add_test_framework GoogleTest "${GTEST_TAG#v}"
cat /versions.json
