BINDIR  ?= $(HOME)/bin
SCRIPTS := $(wildcard vcv-*.sh)

.PHONY: all install uninstall

all:
	@echo "make install    $(BINDIR) にインストール"
	@echo "make uninstall  $(BINDIR) から削除"

install: $(SCRIPTS)
	install -d $(BINDIR)
	install -m 755 $(SCRIPTS) $(BINDIR)/

uninstall:
	rm -f $(addprefix $(BINDIR)/,$(SCRIPTS))
