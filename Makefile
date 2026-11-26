.PHONY: dict test lint eval macos macos-test install-macos flutter-ffi flutter-test flutter clean

dict:
	./scripts/fetch_and_build_dict.sh

test:
	cargo test --workspace

lint:
	cargo clippy --workspace --all-targets -- -D warnings

eval:
	cargo run --release -p zhuo-cli -- eval --dict data/compiled/system.zdict

macos:
	./scripts/build_macos.sh

macos-test:
	./scripts/build_macos.sh --test

install-macos:
	./scripts/install_macos.sh

flutter-ffi:
	./scripts/build_flutter_ffi.sh

flutter-test:
	./scripts/build_flutter.sh --test --skip-ios --skip-android

flutter:
	./scripts/build_flutter.sh --test

clean:
	cargo clean
	rm -rf build/macos platforms/macos/ZhuoInput.xcodeproj
