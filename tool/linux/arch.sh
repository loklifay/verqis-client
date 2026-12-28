case "$(uname -m)" in
  x86_64)
    flutter_arch=x64 package_arch=amd64 library_dir=x86_64-linux-gnu ;;
  aarch64)
    flutter_arch=arm64 package_arch=arm64 library_dir=aarch64-linux-gnu ;;
  *)
    echo "No Linux build for $(uname -m)" >&2
    exit 1 ;;
esac
