#!/usr/bin/env bash
BUMP_TYPE=$1
DEPLOY=$2
TARGET_IP=$3

cd _package
TESTS_PASSED=$(bash ./check-tests.sh);

if [ "$TESTS_PASSED" == "FALSE" ]; then
    echo -e "\e[31mTESTS FAILED: Exiting\e[0m"
    cargo test
    exit 1
else
    echo -e "\e[32mTESTS PASSED: Continuing\e[0m"
    ## build tsr-beam-manager
    echo "Building tsr-beam-manager"
    cd ~/dev/tsr-beam-manager
    cargo build --release

    cd ~/dev/rustic-tsr-prism
    cp ~/dev/tsr-beam-manager/target/release/tsr-beam-manager _package/tsr_prism/usr/local/bin/tsr-beam-manager

    bash _package/copy-supporting-files.sh

    cargo build --release
    cp target/release/tsr-prism _package/tsr_prism/usr/local/bin/tsr-prism

    # Create the Debian package
    echo "Creating Debian package"
    cd _package

    echo $PWD

    CONTROL_FILE="tsr_prism/DEBIAN/control"
    # Extract version number (e.g., "0.0.1" from "Version: 0.0.1")
    VERSION_LINE=$(grep '^Version:' "$CONTROL_FILE")
    VERSION=$(echo "$VERSION_LINE" | awk '{print $2}')

    # Validate semantic version format (major.minor.patch)
    if ! echo "$VERSION" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$'; then
        echo "Error: Version '$VERSION' is not in semantic format (major.minor.patch)"
        exit 1
    fi

    # Split version into major, minor, patch
    MAJOR=$(echo "$VERSION" | cut -d. -f1)
    MINOR=$(echo "$VERSION" | cut -d. -f2)
    PATCH=$(echo "$VERSION" | cut -d. -f3)

    echo "MAJOR $MAJOR, MINOR $MINOR, PATCH $PATCH"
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

    sed -i "s/^Version: .*/Version: $NEW_VERSION/" $CONTROL_FILE

    echo "Packaging TSR for x86_64"
    bash ./build-deb.sh tsr_prism

    if [ "$DEPLOY" == "true" ]; then
      echo "Deploying to $TARGET_IP"
      bash ./deploy.sh $TARGET_IP n1
    fi
fi

