.PHONY: dict test lint eval macos macos-test install-macos run-release package-macos package-releases website-serve website-lint deploy-cloudflare flutter-ffi flutter-test flutter clean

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

# make run-release            -> auto-pick the only target
# make run-release ARGS=macos -> explicit target
run-release:
	./run_release.sh $(ARGS)

package-macos:
	./scripts/package_macos.sh

package-releases:
	./scripts/package_releases.sh

website-lint:
	python3 scripts/lint_website_design.py
	python3 scripts/check_website.py

website-serve:
	python3 -m http.server 8788 --bind 127.0.0.1 --directory website

deploy-cloudflare:
	./scripts/deploy_cloudflare.sh

flutter-ffi:
	./scripts/build_flutter_ffi.sh

flutter-test:
	./scripts/build_flutter.sh --test --skip-ios --skip-android

flutter:
	./scripts/build_flutter.sh --test

clean:
	cargo clean
	rm -rf build/macos platforms/macos/ZhuoInput.xcodeproj
