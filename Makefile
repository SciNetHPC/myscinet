
.PHONY: gettext
gettext:
	podman compose exec myscinet mix gettext.extract
	podman compose exec myscinet mix gettext.merge priv/gettext

.PHONY: format
format:
	podman compose exec myscinet mix format
