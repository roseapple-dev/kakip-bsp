# OpenCVA: OpenCV 4.9.0 release tarball + Renesas AI SDK v8.00 meta-rz-opencva
# patches (patch/opencva/series), built in-chroot (tools/build_opencva.sh).
OPENCVA_VER := 4.9.0
OPENCVA_URL := https://github.com/opencv/opencv/archive/refs/tags/$(OPENCVA_VER).tar.gz

fetch-opencva:
	@if [ ! -f $(DLDIR)/opencv-$(OPENCVA_VER).tar.gz ]; then \
		echo "[FETCH] opencv-$(OPENCVA_VER).tar.gz <- $(OPENCVA_URL)"; \
		mkdir -p $(DLDIR); \
		wget -q -O $(DLDIR)/opencv-$(OPENCVA_VER).tar.gz $(OPENCVA_URL) \
			|| { rm -f $(DLDIR)/opencv-$(OPENCVA_VER).tar.gz; echo "[ERROR] download failed"; exit 1; }; \
	fi
	@cd $(DLDIR) && grep " \./opencv-$(OPENCVA_VER).tar.gz$$" SHA256SUMS | sha256sum -c --quiet - \
		|| { echo "[ERROR] checksum mismatch: opencv-$(OPENCVA_VER).tar.gz"; exit 1; }
.PHONY: fetch-opencva
FETCH_TARGETS += fetch-opencva
