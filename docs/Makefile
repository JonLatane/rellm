.PHONY: docs documentation html_docs graphs branding

docs: documentation html_docs

PROTOS_DIR := $(abspath $(CURDIR)/../protos)

documentation:
	docker run --rm -v $(CURDIR):/out -v $(PROTOS_DIR):/protos pseudomuto/protoc-gen-doc --doc_opt=markdown,protocol.md rellm.proto authentication.proto visibility_moderation.proto permissions.proto users.proto media.proto messages.proto posts.proto events.proto groups.proto server_configuration.proto federation.proto sync.proto ai_providers.proto market.proto inbox.proto contact_integrations.proto
	node join-table-rows.js protocol.md

html_docs: documentation
	npm i markdown-to-html-cli -g
	markdown-to-html --source protocol.md --output protocol.html --github-corners https://github.com/JonLatane/rellm --style 'markdown-style { padding-top: 40px!important; }' --title 'Rellm Protocol Documentation'
	node -e "const f='protocol.html'; const js=require('fs').readFileSync('toc-sidebar.js','utf8'); \
		require('fs').writeFileSync(f, require('fs').readFileSync(f,'utf8').replace('</body>', '<script>'+js+'</script></body>'));"

graphs:
	cd architecture && dot -Tsvg Kubernetes_Deployment.dot -o Kubernetes_Deployment.svg
	cd architecture && dot -Gdpi=150 -Twebp Kubernetes_Deployment.dot -o Kubernetes_Deployment.webp
	cd architecture && dot -Tsvg Traefik_Kubernetes_Deployment.dot -o Traefik_Kubernetes_Deployment.svg
	cd architecture && dot -Gdpi=150 -Twebp Traefik_Kubernetes_Deployment.dot -o Traefik_Kubernetes_Deployment.webp
	cd architecture && dot -Tsvg Service_Architecture.dot -o Service_Architecture.svg
	cd architecture && dot -Gdpi=150 -Twebp Service_Architecture.dot -o Service_Architecture.webp
#	cd architecture && neato -Tsvg Service_Architecture.dot -o Service_Architecture.svg

# Brand artwork (icons, logos, favicons for Rellm, Bull City Social, Oak City Social, Jonline) lives in branding/,
# with its own Makefile: see branding/README.md.
branding:
	$(MAKE) -C branding
