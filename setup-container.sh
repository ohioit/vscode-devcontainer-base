#!/bin/bash
PRE_CONFIG_HOOKS=/usr/local/lib/devcontainer/hooks.d/pre-start
POST_CONFIG_HOOKS=/usr/local/lib/devcontainer/hooks.d/post-start

if [[ -n "${HOST_HOME}" ]] && [[ -d "${HOST_HOME}/.devcontainer/hooks.d/pre-start" ]]; then
    echo "Running user pre-configure hooks..."
    for HOOK in "${HOST_HOME}/.devcontainer/hooks.d/pre-start}"/*; do
        echo " - ${HOOK}..."
        ${HOOK}
    done
fi

if [[ -d "${PRE_CONFIG_HOOKS}" ]] && [ "$(ls -A "${PRE_CONFIG_HOOKS}")" ]; then
    echo "Running image pre-configure hooks..."
    for HOOK in "${PRE_CONFIG_HOOKS}"/*; do
        echo " - ${HOOK}..."
        ${HOOK}
    done
fi

mkdir -p /home/vscode/.docker "${DOCKER_CONFIG:-/home/vscode/.docker}" /home/vscode/.kube /home/vscode/.config/helm || true

if [[ -z "${HOST_HOME}" ]]; then
    echo "Warning: HOST_HOME environment variable is not, unable to setup user customizations. This means that things like docker, helm, kubectl, and skaffold will not work" 1>&2
elif [[ ! -d "${HOST_HOME}" ]]; then
    echo "Warning: Your home directory does not seem to be available at ${HOST_HOME}. This means things like docker, helm, kubectl, and skaffold will not work" 1>&2
else
    echo "Setting up Kubernetes..."

    if [[ ! -e "${HOST_HOME}/.kube/config" ]]; then
        echo "Warning: Kubeconfig not found in ${HOST_HOME}/.kube/config. Run adp-connect on your host to set it up. Your Kubernetes clusters will not be accessible until you do this and restart this container." 1>&2
    else
        echo "✓ Found kubeconfig at ${HOST_HOME}/.kube/config"
        sudo cp "${HOST_HOME}/.kube/config" /home/vscode/.kube/config
        sudo chown vscode:vscode /home/vscode/.kube/config
    fi

    echo "Setting up Helm..."

    HELM_REPOSITORIES_YAML=/home/vscode/.config/helm/repositories.yaml
    HOST_HELM_REPOSITORIES_YAML=""
    for HOST_HELM in "${HOST_HOME}/.config/helm/repositories.yaml" "${HOST_HOME}/Library/Preferences/helm/repositories.yaml"; do
        if [[ -e "${HOST_HELM}" ]]; then
            HOST_HELM_REPOSITORIES_YAML="${HOST_HELM}"
            echo "✓ Found Helm repositories configuration at ${HOST_HELM_REPOSITORIES_YAML}"
        fi
    done

    if [[ -n "${HOST_HELM_REPOSITORIES_YAML}" ]]; then
        sudo cp "${HOST_HELM_REPOSITORIES_YAML}" "${HELM_REPOSITORIES_YAML}"
        sudo chown vscode:vscode "${HELM_REPOSITORIES_YAML}"
    else
        echo "Note: No user helm repositories were found in ${HOST_HOME}/.config/helm/repositories.yaml. That's fine if you only use OCI charts." 1>&2
    fi

    # The host's adp-connect profile names the organization's servers.
    PROFILE="/home/vscode/.config/adp-connect/profile.yaml"
    if [[ -e "${HOST_HOME}/.config/adp-connect/profile.yaml" ]]; then
        echo "✓ Found adp-connect profile at ${HOST_HOME}/.config/adp-connect/profile.yaml"
        mkdir -p "$(dirname "${PROFILE}")"
        sudo cp "${HOST_HOME}/.config/adp-connect/profile.yaml" "${PROFILE}"
        sudo chown vscode:vscode "${PROFILE}"
    fi

    echo "Setting up Docker and Helm registry logins..."
    # Copies the host's Docker and Helm registry logins into ${DOCKER_CONFIG}
    # and Helm's registry config, so both work with or without VS Code
    # attached, and reports on the registries the profile lists (which
    # `adp-connect` on the host offers to log into).
    PROFILE_REGISTRIES=()
    if [[ -f "${PROFILE}" ]]; then
        while IFS= read -r REGISTRY; do
            [[ -n "${REGISTRY}" ]] && PROFILE_REGISTRIES+=("${REGISTRY}")
        done < <(yq -r '.registries[].registry // ""' "${PROFILE}" 2>/dev/null)
    fi
    /usr/local/bin/sync-registry-credentials "${PROFILE_REGISTRIES[@]}"

    for WORKSPACE in /workspaces/*; do
        if [[ -e "${WORKSPACE}/helm/Chart.yaml" ]]; then
            for DEPENDENCY in $(helm dep list "${WORKSPACE}/helm" | grep -v NAME | awk '{ print $3 }'); do
                if [[ "${DEPENDENCY}" = "oci://"* ]]; then
                    echo "Skipping OCI dependency ${DEPENDENCY}"
                    continue
                fi

                if ! [[ -e "${HELM_REPOSITORIES_YAML}" ]] || ! (yq -r '.repositories[].url' "${HELM_REPOSITORIES_YAML}" | grep -q '^'"${DEPENDENCY}"'$'); then
                    DEPENDENCY_NAME=$(echo "${DEPENDENCY}" | sed -r 's/https?:\/\/(.*)/\1/' | sed -r 's/[\,\/]/-/g')
                    if ! yq -r '.repositories[].name' "${HELM_REPOSITORIES_YAML}" | grep -q '^'"${DEPENDENCY_NAME}"'$'; then
                        echo "Adding Helm repository for ${DEPENDENCY_NAME} from current project."
                        helm repo add "${DEPENDENCY_NAME}" "${DEPENDENCY}"
                    fi
                fi
            done
        fi
    done
fi

# Post config hooks
if [[ -d "${POST_CONFIG_HOOKS}" ]] && [ "$(ls -A "${POST_CONFIG_HOOKS}")" ]; then
    echo "Running image post-configure hooks..."
    for HOOK in "${POST_CONFIG_HOOKS}"/*; do
        echo "- ${HOOK}..."
        ${HOOK}
    done
fi

if [[ -n "${HOST_HOME}" ]] && [[ -d "${HOST_HOME}/.devcontainer/hooks.d/post-start" ]]; then
    echo "Running user post-configure hooks..."
    for HOOK in "${HOST_HOME}/.devcontainer/hooks.d/post-start"/*; do
        echo " - ${HOOK}..."
        ${HOOK}
    done
fi


if [[ -d "${HOST_HOME}" ]]; then
    echo "Note: Your host home directory is avaialble at ${HOST_HOME}"
fi

echo "✓ Container setup done! Please close this window."
