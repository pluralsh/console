defmodule Console.Plural.Queries do
  @page_info """
    fragment PageInfo on PageInfo {
      endCursor
      hasNextPage
    }
  """

  @repository_fragment """
    fragment RepositoryFragment on Repository {
      id
      name
      icon
      description
    }
  """

  @configuration_fragment """
    fragment RecipeConfigurationFragment on RecipeConfiguration {
      name
      type
      default
      placeholder
      documentation
      optional
      condition { operation field value }
      validation { type regex message }
    }
  """

  @recipe_item_fragment """
    fragment RecipeItemFragment on RecipeItem {
      id
      configuration { ...RecipeConfigurationFragment }
    }
    #{@configuration_fragment}
  """

  @recipe_section_fragment """
    fragment RecipeSectionFragment on RecipeSection {
      id
      repository { ...RepositoryFragment }
      recipeItems { ...RecipeItemFragment }
      configuration { ...RecipeConfigurationFragment }
    }
    #{@recipe_item_fragment}
    #{@repository_fragment}
  """

  @recipe_fragment """
    fragment RecipeFragment on Recipe {
      id
      name
      description
      provider
      restricted
      oidcSettings {
        domainKey
        uriFormat
        uriFormats
        authMethod
        subdomain
      }
    }
  """

  @incident_fragment """
    fragment IncidentFragment on Incident {
      id
      title
      description
      severity
      status
    }
  """

  @oidc_provider_fragment """
    fragment OIDCProviderFragment on OidcProvider {
      id
      name
      description
      clientId
      clientSecret
      authMethod
      redirectUris
      bindings {
        user { id name email }
        group { id name }
      }
    }
  """

  @installation_fragment """
    fragment InstallationFragment on Installation {
      id
      repository { ...RepositoryFragment }
      oidcProvider { ...OIDCProviderFragment }
    }
    #{@repository_fragment}
    #{@oidc_provider_fragment}
  """

  @stack_fragment """
    fragment StackFragment on Stack {
      id
      name
      bundles { ...RecipeFragment }
      sections { ...RecipeSectionFragment }
    }
    #{@recipe_fragment}
    #{@recipe_section_fragment}
  """

  @installation_query """
    query Installations($first: Int!, $cursor: String) {
      installations(first: $first, after: $cursor) {
        pageInfo { endCursor hasNextPage }
        edges {
          node { ...InstallationFragment }
        }
      }
    }
    #{@installation_fragment}
  """

  @get_installation_q """
    query Installation($name: String!) {
      installation(name: $name) {
        ...InstallationFragment
      }
    }
    #{@installation_fragment}
  """

  @incident_message_sub """
    subscription Incident($id: ID) {
      incidentMessageDelta(incidentId: $id) {
        delta
        payload { id text incident { id repository { name } } }
      }
    }
  """

  @create_message """
    mutation Create($incidentId: ID!, $attributes: IncidentMessageAttributes!) {
      createMessage(incidentId: $incidentId, attributes: $attributes) { id }
    }
  """

  @me_query """
    query {
      me { id email }
    }
  """

  @create_queue """
    mutation Create($attributes: UpgradeQueueAttributes!) {
      createQueue(attributes: $attributes) { id }
    }
  """

  @ping_cluster """
    mutation PingCluster($attributes: ClusterPingAttributes!) {
      pingCluster(attributes: $attributes) {
        id
      }
    }
  """

  @search_repositories """
    query SearchRepos($query: String!, $first: Int, $cursor: String) {
      repositories(q: $query, first: $first, after: $cursor, installed: false) {
        pageInfo { ...PageInfo }
        edges { node { ...RepositoryFragment } }
      }
    }
    #{@page_info}
    #{@repository_fragment}
  """

  @list_recipes """
    query Recipes($id: ID!, $cursor: String, $provider: Provider) {
      recipes(repositoryId: $id, first: 20, after: $cursor, provider: $provider) {
        pageInfo { ...PageInfo }
        edges { node { ...RecipeFragment } }
      }
    }
    #{@page_info}
    #{@recipe_fragment}
  """

  @get_recipe """
    query Recipe($id: ID!) {
      recipe(id: $id) {
        ...RecipeFragment
        repository { ...RepositoryFragment }
        recipeSections { ...RecipeSectionFragment }
        recipeDependencies { ...RecipeFragment }
      }
    }
    #{@repository_fragment}
    #{@recipe_fragment}
    #{@recipe_section_fragment}
  """

  @install_recipe """
    mutation Install($id: ID!, $ctx: Map!) {
      installRecipe(recipeId: $id, context: $ctx) {
        id
      }
    }
  """

  @install_stack """
    mutation Install($name: String!, $provider: Provider!) {
      installStack(name: $name, provider: $provider) {
        ...RecipeFragment
      }
    }
    #{@recipe_fragment}
  """

  @get_stack """
    query Stack($name: String!, $provider: Provider!) {
      stack(name: $name, provider: $provider) {
        ...StackFragment
      }
    }
    #{@stack_fragment}
  """

  @oidc_upsert """
    mutation OIDC($id: ID!, $attributes: OidcAttributes!) {
      upsertOidcProvider(installationId: $id, attributes: $attributes) {
        id
      }
    }
  """

  @oidc_create """
    mutation Create($attributes: OidcAttributes!) {
      createOidcProvider(attributes: $attributes) {
        ...OIDCProviderFragment
      }
    }
    #{@oidc_provider_fragment}
  """

  @oidc_update """
    mutation Update($id: ID!, $attributes: OidcAttributes!) {
      updateOidcProvider(id: $id, attributes: $attributes) {
        ...OIDCProviderFragment
      }
    }
    #{@oidc_provider_fragment}
  """

  @oidc_delete """
    mutation Delete($id: ID!) {
      deleteOidcProvider(id: $id) {
        ...OIDCProviderFragment
      }
    }
    #{@oidc_provider_fragment}
  """

  @get_incident """
    query Incident($id: ID!) {
      incident(id: $id) { ...IncidentFragment }
    }
    #{@incident_fragment}
  """

  @create_incident """
    mutation CreateIncident($repository: String, $attributes: IncidentAttributes!) {
      createIncident(repository: $repository, attributes: $attributes) {
        ...IncidentFragment
      }
    }
    #{@incident_fragment}
  """

  @update_incident """
    mutation UpdateIncident($id: ID!, $attributes: IncidentAttributes!) {
      updateIncident(id: $id, attributes: $attributes) {
        ...IncidentFragment
      }
    }
    #{@incident_fragment}
  """

  # licensing hinges on this query, so it must only ever use fields every deployed Plural api serves. Newer fields go
  # in @account_q, which falls back to this whenever the api rejects it (see Console.Plural.Accounts.account/0)
  @account_core_fields """
    grandfatheredUntil
    delinquentAt
    availableFeatures { cd vpn userManagement audit databaseManagement }
    subscription {
      id
      plan { id name period maximumClusters }
    }
  """

  @account_core_q """
    query {
      account {
        #{@account_core_fields}
      }
    }
  """

  @account_q """
    query {
      account {
        #{@account_core_fields}
        cutoffAt
      }
    }
  """

  @repo_q """
    query Repository($name: String!) {
      repository(name: $name) {
        ...RepositoryFragment
        docs { path content }
      }
    }
    #{@repository_fragment}
  """

  @ai_q """
    query Ai($prompt: String!) {
      helpQuestion(prompt: $prompt)
    }
  """

  def ai_query(), do: @ai_q

  def installation_query(), do: @installation_query

  def get_installation_query(), do: @get_installation_q

  def external_token_mutation(), do: "mutation { externalToken }"

  def incident_message_subscription(), do: @incident_message_sub

  def create_message_mutation(), do: @create_message

  def create_queue_mutation(), do: @create_queue

  @record_ai_usage """
    mutation Record($attributes: AiUsageAttributes!) {
      recordAiUsage(attributes: $attributes)
    }
  """

  def record_ai_usage_mutation(), do: @record_ai_usage

  def ping_cluster_mutation(), do: @ping_cluster

  def me_query(), do: @me_query

  def search_repositories_query(), do: @search_repositories

  def list_recipes_query(), do: @list_recipes

  def get_recipe_query(), do: @get_recipe

  def install_recipe_mutation(), do: @install_recipe

  def upsert_oidc_provider(), do: @oidc_upsert

  def create_oidc_provider(), do: @oidc_create

  def delete_oidc_provider(), do: @oidc_delete

  def update_oidc_provider(), do: @oidc_update

  def get_incident_query(), do: @get_incident

  def update_incident_mutation(), do: @update_incident

  def create_incident_mutation(), do: @create_incident

  def get_stack_query(), do: @get_stack

  def install_stack_mutation(), do: @install_stack

  def account_query(), do: @account_q

  def account_core_query(), do: @account_core_q

  def repository_query(), do: @repo_q
end
