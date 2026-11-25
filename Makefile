.PHONY: dict test lint eval macos macos-test install-macos clean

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

clean:
	cargo clean
	rm -rf build/macos platforms/macos/ZhuoInput.xcodeproj
