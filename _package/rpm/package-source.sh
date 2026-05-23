#!/bin/bash
BUMP_TYPE=$1
PKG_SUPPORTING_FILES_PATH=_package/rpm/
cd ~/dev/prism/

## Copying and setting config file to default values
cp ./core/config.toml $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^installed = true/installed = false/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^cert = .*/cert = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^client_name = .*/client_name = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^location_name = .*/location_name = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^name = .*/name = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^sn = .*/sn = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml
sed -i "s/^url = .*/url = \"\"/" $PKG_SUPPORTING_FILES_PATH/config.toml

cp ./core/.env $PKG_SUPPORTING_FILES_PATH/.env
sed -i "s/^ENV=dev/ENV=prod/" $PKG_SUPPORTING_FILES_PATH/.env
sed -i "s/^HTTP_ONLY=true/HTTP_ONLY=false/" $PKG_SUPPORTING_FILES_PATH/.env

# Increasing the version number
VER_FILE="./core/Cargo.toml"
# Extract version number (e.g., "0.0.1" from "Version: 0.0.1")
#VERSION_LINE=$(grep '^version = ' "$VER_FILE")
#VERSION=$(echo "$VERSION_LINE" | awk '{print $3}')
#VERSION="${VERSION//\"/}"  # Remove quotes if present
#VERSION=$(echo "$VERSION" | awk '{$1=$1};1')

VERSION_LINE=$(awk '/^\[package\]/ {p=1; next} p && /^version = / {print; exit}' "$VER_FILE")
if [ -z "$VERSION_LINE" ]; then
    echo "Error: version line not found in $VER_FILE under [package]"
    exit 1
fi
echo "VERSION_LINE: [$VERSION_LINE]"

echo "VERSION LINE: $VERSION_LINE"
VERSION=$(echo "$VERSION_LINE" | awk -F'"' '{print $2}' | tr -d '[:space:]')
echo "Current version $VERSION"
# Validate semantic version format (major.minor.patch)
if ! echo "$VERSION" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
    echo "Error: version '$VERSION' is not in semantic format (major.minor.patch)"
    exit 1
fi

TEST=$(echo $VERSION | cut -d. -f3)
echo "Test: $VERSION :: $TEST"

# Split version into major, minor, patch
MAJOR=$(echo $VERSION | cut -d. -f1)
MINOR=$(echo $VERSION | cut -d. -f2)
PATCH=$(echo $VERSION | cut -d. -f3)

echo "CURRENT: MAJOR $MAJOR, MINOR $MINOR, PATCH $PATCH"
# Increment version based on bump type
case "$BUMP_TYPE" in
    major)
        MAJOR=$((MAJOR + 1))
        MINOR=0
        PATCH=0
        ;;
    minor)
        MINOR=$((MINOR + 1))
        PATCH=0
        ;;
    patch)
        PATCH=$((PATCH + 1))
        ;;
esac

# Construct new version
NEW_VERSION="$MAJOR.$MINOR.$PATCH"

echo "Bumping from ${VERSION} to $NEW_VERSION"
sed -i "s/^version = .*/version = \"$NEW_VERSION\"/" "$VER_FILE"

if [ $? -ne 0 ]; then
  echo "Failed to build tsr-beam-manager"
  exit 1
fi

# Building release for RPM package
cargo build --release

# Stripping symbols from release build
strip target/release/beam-manager
strip target/release/core
if [ $? -ne 0 ]; then
  echo "Failed to build the project"
  exit 1
fi

cd ./core
# Creating RPM file
cargo generate-rpm
latest_rpm=$(ls -t target/generate-rpm/*.rpm | head -n1)
echo "New Version: $NEW_VERSION"