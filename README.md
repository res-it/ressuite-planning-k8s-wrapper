# Planning Helm Wrapper

Il wrapper installa il chart ufficiale `planning` come dipendenza. In modalità
`external` crea le tre ConfigMap applicative nello stesso namespace della release
e Planning le monta nei pod.

## Preparazione

1. Verificare in `Chart.yaml` la versione esatta e il repository della dipendenza
   `planning`. La configurazione iniziale punta al repository Nexus `helm-release`
   per la versione `7.0.0`. Il pacchetto della dipendenza deve includere il supporto alla
   chiave `global` nello schema dei valori, perché Helm la propaga ai subchart.
   Per usare un repository privato, pubblicarvi il chart compatibile e
   aggiornare la dipendenza.
2. Il bootstrap legge l'URL del repository da `Chart.yaml`. Se il repository
   richiede autenticazione, copiare `.env.example` in `.env` e compilare
   `HELM_REPO_USERNAME` e `HELM_REPO_PASSWORD`. `HELM_REPO_NAME` è il nome
   locale del repository e ha come valore predefinito `planning-helm-nexus`.
3. Dalla radice del wrapper, eseguire `./planning-helm-bootstrap.sh`. Lo script
   risolve la dipendenza in `charts/` e genera `config/` e `values-template.yaml`.
4. Alla prima preparazione, rinominare `config/` in `files/` e
   `values-template.yaml` in `values.yaml`. Personalizzare entrambi. A ogni
   aggiornamento, rigenerare gli output e confrontarli con `files/` e
   `values.yaml`, conservando le personalizzazioni dell'ambiente.

Il bootstrap supporta `--debug` e `--quiet`. Se gli output generati esistono
già, chiede conferma da terminale. In modalità `--quiet` si interrompe.

## Configurazione applicativa

La prima chiave in `values.yaml` è `planning:`, il nome della dipendenza.
Conservare `planning.configSource.mode: external`. I nomi delle tre ConfigMap
si possono configurare sotto `planning.planning.existingConfigMaps`; quelli
generati dal bootstrap includono il nome della release.

| Chiave in `existingConfigMaps` | File sotto `files/` |
| --- | --- |
| `application` | `PlanningMP_Config.xml` |
| `connections` | `PlanningMP_ConnectionsConfigurationFile.xml` |
| `search` | `PlanningMP_SearchParameters.xml`, `searchParameters.dtd` |

I file generati sono modelli da personalizzare prima dell'installazione.
Versionare la configurazione in un repository privato e tenere le credenziali
reali fuori da Git. Se si modificano i file di una ConfigMap esterna, eseguire
un rollout del Deployment di Planning per far rileggere i file ai pod.

## Validazione e Argo CD

```sh
helm lint .
helm template planning . -n planning
```

Per Argo CD, versionare `Chart.yaml`, `Chart.lock`, la dipendenza in `charts/`,
`templates/`, `files/` e `values.yaml`. Se Argo CD scarica la dipendenza al
momento del rendering, configurare anche l'accesso al repository Helm.

Impostare come destinazione un namespace già esistente. Per preparare i Secret
usare `planning-manager.sh -a setup-secrets` dalla distribuzione del chart
Planning, passando con `-f` il file con i valori della dipendenza (il contenuto
sotto la chiave esterna `planning:`) e con `-n` lo stesso namespace di Argo CD.
