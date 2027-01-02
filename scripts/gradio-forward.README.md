<!-- Story 6.5: added to document the prerequisites and options of gradio-forward.ps1. -->
# gradio-forward

Forwards `svc/gradio` (namespace `arxiv`, GKE cluster `arxiv`) to http://localhost:7861.

The project is `-Project`, or else the current `gcloud` project. The script shows which one it uses.

## Prerequisites

| Requirement | Install |
|---|---|
| Windows PowerShell 5.1 or later | Included with Windows |
| Google Cloud CLI | `winget install --id Google.CloudSDK -e` |
| kubectl | `gcloud components install kubectl` |
| GKE auth plugin | `gcloud components install gke-gcloud-auth-plugin` |
| Google Cloud login | `gcloud auth login` |
| Project | `gcloud config set project <project-id>`, or pass `-Project` |
| Access to the cluster and the `arxiv` namespace | Ask the project owner (needs to read services and port-forward pods) |
| Free local port 7861 | Or pass `-LocalPort` |

The script checks these. With `-Install` it installs missing tools and starts the login.
The cluster credentials are fetched automatically if the context is missing.

## Usage

Run from this `scripts` folder.

```powershell
.\gradio-forward.cmd                   # start forwarding, Ctrl+C to stop
.\gradio-forward.cmd -CheckOnly        # check prerequisites only
.\gradio-forward.cmd -Install          # install what is missing, then start
.\gradio-forward.cmd -LocalPort 8080   # use another local port
.\gradio-forward.cmd -Project <project-id>   # another project
```

Other parameters: `-Region`, `-Zone`, `-Cluster`, `-Namespace`, `-Service`, `-ServicePort`.
