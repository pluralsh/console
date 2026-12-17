.PHONY: help

GCP_PROJECT ?= pluralsh
APP_NAME ?= console
APP_VSN ?= `git describe`
BUILD ?= `git rev-parse --short HEAD`
DKR_HOST ?= dkr.plural.sh
PLRL_WWW ?= ../plural/www/src
dep ?= forge-core
GIT_COMMIT ?= abd123
TARGETARCH ?= amd64
ERLANG_VERSION ?= `grep erlang .tool-versions | cut -d' ' -f2`
REPO_ROOT ?= `pwd`
GIT_HOOKS_PATH = .githooks
TEST_CMD ?= mix deps.get && mix compile && mix test
YARN = node js/.yarn/releases/yarn-4.17.1.cjs --cwd js

help:
	@perl -nle'print $& if m{^[a-zA-Z_-]+:.*?## .*$$}' $(MAKEFILE_LIST) | sort | awk 'BEGIN {FS = ":.*?## "}; {printf "\033[36m%-30s\033[0m %s\n", $$1, $$2}'

find-k8s-version:
	curl -Ls https://dl.k8s.io/release/stable.txt | tr -d v | cut -d '.' -f 1,2 > KUBE_VERSION

find-versions: find-versions-aws find-versions-azure find-versions-gcloud

find-versions-aws:
	aws eks describe-addon-versions --region=eu-west-1 | jq -r ".addons[] | .addonVersions[] | .compatibilities[] | .clusterVersion" | sort | uniq > static/k8s-versions/eks.json

find-versions-azure:
	az aks get-versions --location eastus --output json > static/k8s-versions/aks.json

find-versions-gcloud:
	gcloud container get-server-config --zone=us-central1-f --format=json > static/k8s-versions/gke.json

pull-ollama-helm-chart: ## update ollama Helm chart
	helm repo add ollama-helm https://otwld.github.io/ollama-helm/
	helm repo update
	rm -rf charts/ollama
	helm pull ollama-helm/ollama --untar --untardir charts

download-deprecations:
	curl -L https://raw.githubusercontent.com/FairwindsOps/pluto/refs/heads/master/versions.yaml --output static/versions.yml

download-cost:
	curl -L https://raw.githubusercontent.com/opencost/opencost/refs/heads/develop/configs/alibaba.json --output priv/cost/alibaba.json
	curl -L https://raw.githubusercontent.com/opencost/opencost/refs/heads/develop/configs/aws.json --output priv/cost/aws.json
	curl -L https://raw.githubusercontent.com/opencost/opencost/refs/heads/develop/configs/azure.json --output priv/cost/azure.json
	curl -L https://raw.githubusercontent.com/opencost/opencost/refs/heads/develop/configs/gcp.json --output priv/cost/gcp.json
	curl -L https://raw.githubusercontent.com/opencost/opencost/refs/heads/develop/configs/oracle.json --output priv/cost/oracle.json

build: ## Build the Docker image
	docker build --build-arg GIT_COMMIT=$(GIT_COMMIT) \
		--build-arg TARGETARCH=$(TARGETARCH) \
		-t $(APP_NAME):$(APP_VSN) \
		-t $(APP_NAME):latest \
		-t gcr.io/$(GCP_PROJECT)/$(APP_NAME):$(APP_VSN) \
		-t $(DKR_HOST)/console/$(APP_NAME):$(APP_VSN) .

helm-dependencies-rapid:
	cd charts/console-rapid && helm dependency update

helm-dependencies: ## updates helm deps for all key charts
	cd charts/console && helm dependency update

push: ## push to gcr
	docker push gcr.io/$(GCP_PROJECT)/$(APP_NAME):$(APP_VSN)
	docker push $(DKR_HOST)/console/$(APP_NAME):$(APP_VSN)

reshim: ## reshims erlang into asdf
	cp -r /opt/homebrew/opt/erlang@26/lib/erlang ~/.asdf/installs/erlang/$(ERLANG_VERSION)
	asdf reshim erlang $(ERLANG_VERSION)

deploy: ## deploy artifacts to plural
	cd plural && plural apply

secrets: ## dir to manage random secret
	mkdir secrets

data: ## dir for test sqlite data
	mkdir data

testup: secrets data ## sets up dependent services for test
	docker compose up -d
	# Sleep since we need to wait for services to start
	# @echo "Waiting 15 seconds for containers to start..."
	# @sleep 10
	# @echo "Creating OpenSearch domain (opensearch-local)..."
	# # access key id, secret access key, session token must be the same values as in config/test.exs under :opensearch
	# aws configure set aws_access_key_id test-access-key --no-cli-pager
	# aws configure set aws_secret_access_key test-secret-key --no-cli-pager
	# aws configure set aws_session_token test-session-token --no-cli-pager
	# aws configure set aws_default_region us-east-1 --no-cli-pager
	# # create opensearch domain but use the sigv4-proxy endpoint (localhost:4567 as set in docker-compose.yml)
	# aws opensearch create-domain \
	#     --domain-name opensearch-local \
	#     --engine-version "OpenSearch_2.11" \
	#     --cluster-config InstanceType=t3.small.search,InstanceCount=1 \
	#     --ebs-options EBSEnabled=true,VolumeType=gp2,VolumeSize=10 \
	#     --endpoint-url http://localhost:4567 \
	#     --region us-east-1 \
	# 	--no-cli-pager
	# @echo "Test environment setup complete."

testdown: ## tear down test dependencies
	docker compose down

test-full: ## run test suite in docker (TEST_CMD=...)
	@CONSOLE_CMD='"export MIX_ENV=test && $(TEST_CMD)"' docker compose -f docker-compose.test.yml up --attach=console --build --abort-on-container-exit --exit-code-from console; \
	status=$$?; \
	docker compose -f docker-compose.test.yml down; \
	exit $$status

migration:
	MIX_ENV=test mix ecto.gen.migration $(name)

js-lint: ## lints all JavaScript workspaces
	$(YARN) lint

js-test: ## runs JavaScript unit tests
	$(YARN) test

web: ## starts a local webserver
	$(YARN) workspace console start

documentation: ## starts the documentation site locally
	$(YARN) workspace @pluralsh/documentation dev

documentation-routes: ## regenerates the documentation route index
	$(YARN) workspace @pluralsh/documentation generate:route-index

documentation-sync: ## syncs generated documentation from in-repo sources
	$(MAKE) --directory=js/documentation sync

gql-codegen: ## generates introspection information for our graph
	$(YARN) workspace console graphql:codegen

yarn-add: ## adds a yarn dep
	$(YARN) workspace console add $(dep)

release-vsn: # tags and pushes a new release
	@read -p "Version: " tag; \
	git checkout master; \
	git pull --rebase; \
	git tag -a $$tag -m "new release"; \
	git push origin $$tag

release-agentk-vsn: # tags and pushes a new release for agentk
	@read -p "Version: " tag; \
	git checkout master; \
	git pull --rebase; \
	git tag -a go/agentk/$$tag -m "agentk release $$tag"; \
	git push origin go/agentk/$$tag

release-agent-vsn: # tags and pushes a new release for deployment-operator
	@read -p "Version: " tag; \
	clean_tag=$${tag#v}; \
	git checkout master; \
	git pull --rebase; \
	git tag -a go/deployment-operator/v$$clean_tag -m "deployment-operator release v$$clean_tag"; \
	git push origin go/deployment-operator/v$$clean_tag

openapi-schema:
	MIX_ENV=test mix openapi.dump Console.OpenAPI --pretty -o schema/openapi.json

update-schema: openapi-schema
	MIX_ENV=test mix absinthe.schema.sdl --schema Console.GraphQl  schema/schema.graphql
	$(YARN) workspace console graphql:codegen
	$(YARN) workspace console fix
	@$(MAKE) --directory go/client --no-print-directory generate
	MIX_ENV=test mix federation.documents

k3s:  ## starts a k3d cluster for testing
	@read -p "cluster name: " name; \
	k3d cluster create $$name --image docker.io/rancher/k3s:v1.26.11-k3s2

kind:  ## starts a kind cluster for testing
	@read -p "cluster name: " name; \
	kind create cluster --name $$name --image kindest/node:v1.23.4

delete-tag:  ## deletes a tag from git locally and upstream
	@read -p "Version: " tag; \
	git tag -d $$tag; \
	git push origin :$$tag

latest-version: # finds latest release version
	git tag | tr - \~ | sort -V | tr \~ -

latest-agent-version: # finds latest agent release version
	git tag | grep '^go/deployment-operator/' | tr - \~ | sort -V | tr \~ -

install-git-hooks: ## enforces usage of git hooks stored under '.githooks' dir
	@git config --local core.hooksPath ${GIT_HOOKS_PATH}/
	@echo Successfully configured git hooks, \'core.hooksPath\' now points to \'${GIT_HOOKS_PATH}\'.

scrape-addons: ## scrapes cloud addon information and prints to a common format in-repo
	@python3 utils/addons/main.py

proto: .PHONY ## generates protobufs schemas for elixir
	cd go/cloud-query/api/proto && protoc --elixir_out=plugins=grpc:./../../../../lib/cloud_query cloudquery.proto
	cd go/cloud-query/api/proto && protoc --elixir_out=plugins=grpc:./../../../../lib/cloud_query toolquery.proto
	cd proto && pwd && protoc --elixir_out=plugins=grpc:./../lib/grpc console.proto
	cd proto && protoc --elixir_out=plugins=grpc:./../lib/grpc pseudofs.proto

devbox-proto: .PHONY ## generates the devbox.v1 gRPC contract for elixir (lib/grpc/devbox) and go (deployment-operator, kas)
	rm -f lib/grpc/devbox/v1/*.pb.ex
	cd proto && protoc --elixir_out=plugins=grpc:./../lib/grpc devbox/v1/*.proto
	$(MAKE) -C go/deployment-operator devbox-proto
	go/kubernetes-agent/kas/build/protoc.sh devbox
