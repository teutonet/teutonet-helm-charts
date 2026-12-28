{{- define "base-cluster.ingress.isOVN" -}}
  {{- $_ := mustMerge . (pick .context "Values") -}}
  {{- $cloudProvider := .Values.global.autoConfiguration.cloudProvider }}
  {{- if eq $cloudProvider "auto" }}
    {{- $randomNodeProviderID := dig "spec" "providerID" "" (dig "items" (list) (lookup "v1" "Node" "" "") | first | default (dict)) -}}
    {{- if regexMatch "^openstack://" $randomNodeProviderID -}}
      {{- $cloudProvider = "openstack" -}}
    {{- end -}}
  {{- end -}}

  {{- $isOVN := false -}}

  {{- if eq $cloudProvider "openstack" -}}
    {{- with .Values.global.autoConfiguration.openstack -}}
      {{- $cloudConfig := lookup "v1" .cloudConfiguration.type .cloudConfiguration.namespace .cloudConfiguration.name -}}
      {{- if $cloudConfig -}}
        {{- $cloudConfigData := dig "data" .cloudConfiguration.field "" $cloudConfig -}}
        {{- if eq .cloudConfiguration.type "Secret" -}}
          {{- $cloudConfigData = b64dec $cloudConfigData -}}
        {{- end -}}
        {{- $lbProvider := regexFind "lb-provider.*" $cloudConfigData -}}
        {{- if regexMatch "ovn" $lbProvider -}}
          {{- $isOVN = true -}}
        {{- end -}}
      {{- end -}}
    {{- end -}}
  {{- end -}}
  {{- $isOVN -}}
{{- end -}}

{{- define "base-cluster.ingress.useProxyProtocol" -}}
  {{- $_ := mustMerge . (pick .context "Values") -}}
  {{- if and (kindIs "string" .Values.ingress.useProxyProtocol) (eq (toString .Values.ingress.useProxyProtocol) "auto") -}}
    {{/* An undetectable cloud provider counts as not OVN, keeping proxy protocol enabled as a safe default. */}}
    {{- ne (include "base-cluster.ingress.isOVN" (dict "context" .context)) "true" -}}
  {{- else -}}
    {{- .Values.ingress.useProxyProtocol -}}
  {{- end -}}
{{- end -}}
