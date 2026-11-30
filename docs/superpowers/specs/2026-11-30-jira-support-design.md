# Support de JIRA et filtre par assignee

Issue : #6.

## Besoin

- Gérer un board JIRA comme un projet GitHub : la boucle prend les tickets de la colonne « prête », les passe d'une colonne à l'autre, écrit le suivi et le rapport en commentaire du ticket.
- Au setup, choisir le système de tickets : GitHub (issues et projet GitHub, comme aujourd'hui) ou JIRA. Les réglages restent les mêmes : board, colonne de chaque rôle.
- Un réglage de plus pour les deux systèmes : l'assignee pris en compte. Par défaut tout le monde ; s'il est précisé, seuls les tickets de cette personne sont lancés.

## Hors périmètre

- Les PR restent sur GitHub : le dépôt de code est toujours un dépôt GitHub, seul le suivi des tickets change.
- JIRA : pas de création de board, de colonne ou de statut par le plugin. Le setup lit le board et ses colonnes ; il manque une colonne : le setup dit de la créer dans JIRA.
- Pas de conversion Markdown vers le format de JIRA : les commentaires partent en texte brut (API v2), lisibles tels quels.
- Pas de fusion automatique ni de passage en `done` par le plugin : sur JIRA, c'est l'humain (ou une automatisation JIRA) qui pose la colonne `done`.

## Configuration

Nouvelles clés de `.claude/deliver.json` :

| Clé | Obligatoire | Défaut | Rôle |
|---|---|---|---|
| `tracker` | non | `github` | `github` ou `jira` |
| `board.site` | oui avec `jira` | | adresse du site JIRA, `https://…` sans `/` final |
| `board.project` | oui avec `jira` | | clé du projet JIRA (`PROJ`) : seuls ses tickets sont pris |
| `board.number` | oui | | GitHub : numéro du projet ; JIRA : identifiant du board |
| `board.owner` | oui avec `github` | | inchangé |
| `board.statusField` | non, `github` seulement | `Status` | inchangé |
| `assignee` | non | absent | GitHub : login, ou `@me` ; JIRA : `accountId`, ou `@me` |

Avec `jira`, `statuses.<rôle>` porte le **nom d'un statut JIRA** affiché dans une colonne du board : poser une colonne, c'est faire la transition vers ce statut. Les règles actuelles s'appliquent aux deux systèmes (cinq noms distincts, sans guillemet droit). `assignee` : login GitHub ou `@me` avec `github`, chaîne non vide sans guillemet droit avec `jira`.

Identifiants JIRA dans l'environnement, jamais dans le fichier versionné :

- `JIRA_API_TOKEN` (obligatoire) ;
- `JIRA_EMAIL` : présent, authentification de base `email:jeton` (JIRA Cloud) ; absent, jeton personnel en `Authorization: Bearer` (JIRA Data Center).

Le jeton passe à `curl` par un fichier de configuration lu sur un descripteur (`-K <(…)`), jamais en argument visible.

## Identifiant d'un ticket

- GitHub : le numéro (`68`), écrit `#68`.
- JIRA : la clé (`PROJ-12`, motif `^[A-Z][A-Z0-9_]*-[0-9]+$`), écrite telle quelle.

Partout où un numéro d'issue servait : worktree `deliver-<id>` (`deliver-PROJ-12`), session `deliver <réf>` (`deliver #68`, `deliver PROJ-12`), commande `/deliver:manual --auto <réf>`. Le tri du passage se fait par `sort -V` (plus petit numéro d'abord, dans les deux cas). Un worktree `deliver-<nom>` dont le nom n'est pas un identifiant du système configuré reste une livraison sans ticket (ménage à la fusion de sa PR).

## Couche « tickets » de `lib/deliver.sh`

Chaque opération se décline selon `tracker` :

| Opération | GitHub | JIRA |
|---|---|---|
| tickets à trier (`project_issues`) | `items(query:)` du projet, `is:issue is:open repo:<dépôt>` + `assignee:<login>` | `GET /rest/agile/1.0/board/<id>/issue`, JQL `project = "<clé>" AND status in (<ready>, <inProgress>, <needsHuman>, <inReview>)` + `AND assignee = "<accountId>"` (`currentUser()` pour `@me`), paginé par `startAt` |
| tickets terminés (`done_issue_numbers`) | inchangé | même lecture, JQL `project = "<clé>" AND status = "<done>"`, sans filtre d'assignee |
| poser une colonne (`set_status`) | inchangé | `GET /rest/api/2/issue/<clé>/transitions`, transition dont `to.name` est la colonne, `POST` ; aucune transition mais le ticket y est déjà : succès ; sinon échec |
| lire un ticket | `gh issue view --json title,body,url,comments` | `GET /rest/api/2/issue/<clé>?fields=summary,description,comment` |
| commenter | `gh issue comment --body-file` | `POST /rest/api/2/issue/<clé>/comment` |
| suivi (`deliver-progress`) | inchangé | liste des commentaires, `PUT …/comment/<id>` du dernier qui commence par le marqueur, sinon `POST` |

Le filtre d'assignee ne choisit que les nouvelles livraisons : `deliver-tick` lit tous les tickets, puis, à part, ceux de l'assignee (même lecture avec le filtre). Une livraison commencée continue (pause, reprise, revue, ménage) si son ticket change d'assignee.

Commentaires JIRA : le marqueur `<!-- deliver:… -->` d'un commentaire voyage dans une propriété du commentaire (`deliver`, `{"marker": "<nom>"}`), que le format wiki n'altère pas, et la lecture (`expand=properties`) le remet en tête du corps. Un commentaire est fiable si son auteur a la permission `TRANSITION_ISSUES` sur le projet (`GET /rest/api/2/user/permission/search`).

Appels JIRA : une seule fonction, `jira_api <méthode> <chemin> [corps JSON sur l'entrée]`, sur `curl -sS --fail-with-body`, qui lit le site dans la configuration (ou dans l'argument `<site>` des aides du setup). Une erreur HTTP, une réponse non JSON ou une clé attendue absente font échouer la lecture, et le passage s'arrête sans rien changer, comme avec GitHub.

## Exécutables

- `deliver-config` : nouvelles règles de validation ; `deliver-config get .tracker` rend `github` par défaut.
- `deliver-status <id> <rôle>` : accepte l'identifiant du système configuré. `--check` avec JIRA : board lisible (`GET /rest/agile/1.0/board/<id>/configuration`), et les cinq statuts présents dans ses colonnes (identifiants des statuts des colonnes, noms par `GET /rest/api/2/status`).
- `deliver-issue view <id>` (nouveau) : JSON `{"id", "ref", "title", "url", "body", "comments": [{"author", "trusted", "body"}]}`. `trusted` : GitHub, association `OWNER`, `MEMBER` ou `COLLABORATOR` ; JIRA, auteur qui a la permission `TRANSITION_ISSUES` sur le projet (celle qu'il faut pour remettre le ticket en `ready`).
- `deliver-issue comment <id> <fichier>` (nouveau) : poste le fichier en commentaire.
- `deliver-progress <id> <fichier>` : les deux systèmes.
- `deliver-tick`, `deliver-clean` : identifiants en chaîne, sessions et commandes par `issue_ref`, commentaire `<!-- deliver:stalled -->` par la couche tickets, filtre d'assignee aux seuls lancements, sessions comptées seulement si leur nom porte un identifiant du système configuré.
- `deliver-board` (aides du setup, sans configuration) : `jira-boards <site> <projet>` (`GET /rest/agile/1.0/board?projectKeyOrId=`, `[{id, name, type}]`), `jira-columns <site> <board>` (`[{name, statuses: [noms]}]`), `jira-users <site> <recherche>` (`GET /rest/api/2/user/search?query=`, `[{accountId, displayName}]`).

## Skills

- `/deliver:setup` : première question, le système (GitHub recommandé sauf valeur actuelle). JIRA : site, présence de `JIRA_API_TOKEN` (sinon s'arrêter et dire comment l'exporter), clé du projet, board (`jira-boards`), colonnes (`jira-columns`) et rôle de chaque statut. Puis, pour les deux, l'assignee : tout le monde (recommandé), moi (`@me`), ou une personne (login GitHub ; JIRA : `jira-users`).
- `/deliver:manual` : entrée `#N`, `N`, URL d'issue ou clé JIRA ; lecture et commentaires par `deliver-issue` ; seuls les commentaires `trusted` comptent à la reprise. PR : `Closes #N` avec GitHub ; avec JIRA, titre suivi de ` (<clé>)` et ligne `Jira: <clé> (<url>)` à la place, pour l'intégration GitHub de JIRA.
- `/deliver:auto` : textes généralisés (« ticket ») ; aucune logique nouvelle, tout est dans `deliver-tick`.

## Permissions recommandées

`Bash(deliver-issue *)` remplace `Bash(gh issue view *)`, `Bash(gh issue comment *)` et `Bash(gh issue list *)` : les sessions n'appellent plus `gh issue` elles-mêmes. Aucune permission `curl` : les appels JIRA passent par les exécutables du plugin.

## Tests

`curl` doublé par le même script que `gh` et `claude`. Sa clé : `curl.<méthode>.<chemin>`, le chemin de l'URL sans le site ni la requête, `/` remplacé par `-` (`curl.GET.rest-agile-1.0-board-12-issue`). Le corps lu sur l'entrée (`--data-binary @-`) est journalisé comme `--input -`. Couverture : validation, colonne posée par transition, tri JIRA avec et sans assignee, filtre d'assignee GitHub, ménage d'un ticket JIRA terminé, suivi et commentaires JIRA, lecture d'un ticket des deux systèmes, aides du setup.
