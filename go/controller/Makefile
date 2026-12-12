ROOT_DIRECTORY := $(shell dirname $(realpath $(firstword $(MAKEFILE_LIST))))/../..

include $(ROOT_DIRECTORY)/go/paths.mk
include $(WORKSPACES_DIR)/common.mk
include $(TOOLS_MAKEFILE)

# Image tag used to deploy controller with helm
IMG_TAG ?= master

# Config variables used for testing
DEFAULT_PLURAL_CONSOLE_URL := "https://console.plrl-dev-aws.onplural.sh")
PLURAL_CONSOLE_URL := $(if $(PLURAL_CONSOLE_URL),$(PLURAL_CONSOLE_URL),$(DEFAULT_PLURAL_CONSOLE_URL))

# Tool versions
ENVTEST_K8S_VERSION := 1.28.3

# Setting SHELL to bash allows bash commands to be executed by recipes.
# Options are set to exit when a recipe line exits non-zero or a piped command fails.
SHELL = /usr/bin/env bash -o pipefail
.SHELLFLAGS = -ec

##@ General

.PHONY: build
build: manifests generate ## build manager binary
	go build -o bin/manager cmd/*.go

.PHONY: run
run: manifests generate ## run a controller from your host
	go run ./cmd/main.go \
		--console-url=${PLURAL_CONSOLE_URL}/gql

.PHONY: release
release: manifests generate ## builds release version of the app. Requires GoReleaser to work.
	goreleaser build --clean --single-target --snapshot

.PHONY: test
test: TOOL = envtest controller-gen mockery
test: --tool manifests generate genmock ## run tests
	@KUBEBUILDER_ASSETS="$(shell $(ENVTEST) use $(ENVTEST_K8S_VERSION) --bin-dir $(BINARIES_DIR) -p path)" go test -p 1 $$(go list ./... | grep -vE '/e2e|/benchmark') -v

.PHONY: bench
bench: ## run benchmarks
	@go test -bench=. -run=^$ -benchmem -benchtime=1x -v ./test/benchmark
	@go test -count=1 -v ./test/benchmark

.PHONY: e2e
e2e: ## run e2e tests
	@go test ./internal/test/e2e/ -v -ginkgo.v

##@ Codegen

.PHONY: codegen
codegen: TOOL = controller-gen mockery kustomize helmify crd-ref-docs
codegen: --tool manifests generate genmock codegen-helm codegen-crd-docs ## runs all codegen-related targets

.PHONY: manifests
manifests: TOOL = controller-gen
manifests: --tool ## generate WebhookConfiguration, ClusterRole and CustomResourceDefinition objects
	$(CONTROLLER_GEN) rbac:roleName=manager-role crd:generateEmbeddedObjectMeta=true webhook paths="./..." output:crd:artifacts:config=config/crd/bases
	@$(MAKE) -s codegen-chart-crds

.PHONY: generate
generate: TOOL = controller-gen
generate: --tool ## generate code containing DeepCopy, DeepCopyInto, and DeepCopyObject method implementations
	$(CONTROLLER_GEN) object:headerFile=$(BOILERPLATE_FILE) paths="./..."

.PHONY: genmock
genmock: TOOL = mockery
genmock: --tool ## generates mocks before running tests
	$(MOCKERY)

.PHONY: codegen-helm
codegen-helm: TOOL = kustomize helmify
codegen-helm: --tool manifests ## generate controller helm chart with kustomize
	@rm -rf tmp/
	@$(KUSTOMIZE) build config/default | $(HELMIFY) -generate-defaults -image-pull-secrets -crd-dir tmp/charts/controller
	@find tmp/charts/controller -type f -exec sed -i 's/app.kubernetes.io\/managed-by: kustomize/app.kubernetes.io\/managed-by: helm/g' {} \;

.PHONY: codegen-chart-crds
codegen-chart-crds: ## copy CRDs to the controller helm chart
	@cp -a config/crd/bases/. $(CONTROLLER_CHART_DIR)/crds
	@# Rapid releases bump the controller chart and only console-rapid's pin; the stable console
	@# chart keeps the old pin until the next stable release, so only refresh it when the pins match.
	@controller_vsn=$$(awk '/^version:/ {print $$2; exit}' $(CONTROLLER_CHART_DIR)/Chart.yaml); \
	console_pin=$$(awk '/- name: controller$$/ {f=1; next} f && /version:/ {print $$2; exit}' $(CONSOLE_CHART_DIR)/Chart.yaml); \
	if [ "$$controller_vsn" = "$$console_pin" ]; then \
		cd $(CONSOLE_CHART_DIR) && helm dependency update; \
	else \
		echo "skipping helm dependency update for $(CONSOLE_CHART_DIR): pins controller $$console_pin, chart is $$controller_vsn"; \
	fi
	@cd $(CONSOLE_RAPID_CHART_DIR) && helm dependency update

.PHONY: codegen-crd-docs
codegen-crd-docs: TOOL = crd-ref-docs
codegen-crd-docs: --tool ## generate docs from the CRDs
	$(CRDDOCS) --source-path=./api --renderer=markdown --output-path=./docs/api.md --config=$(CRD_REF_DOCS_CONFIG)

##@ Deployment

.PHONY: deploy-crds-kustomize
deploy-crds-kustomize: TOOL = kustomize
deploy-crds-kustomize: --tool manifests ## deploy CRDs into the K8s cluster specified in ~/.kube/config.
	$(KUSTOMIZE) build config/crd | $(KUBECTL) apply -f -

ifndef ignore-not-found
  ignore-not-found = false
endif

.PHONY: undeploy-crds-kustomize
undeploy-crds-kustomize: TOOL = kustomize
undeploy-crds-kustomize: --tool manifests ## undeploy CRDs from the K8s cluster specified in ~/.kube/config. Call with ignore-not-found=true to ignore resource not found errors during deletion.
	$(KUSTOMIZE) build config/crd | $(KUBECTL) delete --ignore-not-found=$(ignore-not-found) -f -

.PHONY: deploy-kustomize
deploy-kustomize: TOOL = kustomize
deploy-kustomize: --tool manifests deploy-crds-kustomize ## deploy controller to the K8s cluster specified in ~/.kube/config.
ifndef PLURAL_CONSOLE_TOKEN
	$(error $$PLURAL_CONSOLE_TOKEN environment variable not set. Deploy will not work.)
endif
	$(KUSTOMIZE) build config/default | $(ENVSUBST) | $(KUBECTL) apply -f -

.PHONY: undeploy-kustomize
undeploy-kustomize: TOOL = kustomize
undeploy-kustomize: --tool manifests ## undeploy controller from the K8s cluster specified in ~/.kube/config. Call with ignore-not-found=true to ignore resource not found errors during deletion.
	$(KUSTOMIZE) build config/default | $(KUBECTL) delete --ignore-not-found=$(ignore-not-found) -f -

.PHONY: deploy-helm
deploy-helm: NAMESPACE := console
deploy-helm: RELEASE_NAME := controller-manager
deploy-helm: manifests ## deploy controller to the K8S cluster specified in ~/.kube/config via helm
	@$(HELM) upgrade --install --create-namespace --namespace $(NAMESPACE) --set consoleUrl=$(PLURAL_CONSOLE_URL) $(RELEASE_NAME) --set controllerManager.manager.image.tag=$(IMG_TAG) $(CONTROLLER_CHART_DIR)

.PHONY: undeploy-helm
undeploy-helm: NAMESPACE := console
undeploy-helm: RELEASE_NAME := controller-manager
undeploy-helm: manifests ## undeploy controller from the K8S cluster specified in ~/.kube/config via helm
	@$(HELM) uninstall --namespace $(NAMESPACE) $(RELEASE_NAME)

##@ Docker Compose

.PHONY: up-docker
up-docker: ## build and run via docker compose
	docker compose -f docker-compose.yml up --build

.PHONY: test-docker
test-docker: ## run tests via docker compose
	@docker compose -f docker-compose.test.yml up --build --abort-on-container-exit --exit-code-from controller-test; \
	status=$$?; \
	docker compose -f docker-compose.test.yml down; \
	exit $$status

.PHONY: build-docker
build-docker: ## build docker image via compose
	docker compose -f docker-compose.yml build

.PHONY: kind-clean
kind-clean: ## delete kind cluster used by docker compose
	docker compose -f docker-compose.yml run --rm kind sh -c "apk add --no-cache curl tar gzip && curl -sSL https://kind.sigs.k8s.io/dl/v0.27.0/kind-linux-amd64 -o /usr/local/bin/kind && chmod +x /usr/local/bin/kind && kind delete cluster --name $${KIND_CLUSTER_NAME:-controller} || true"
