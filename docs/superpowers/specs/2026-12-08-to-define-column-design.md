# Colonne « To be defined » : préparation des tickets par la boucle

Conception du 2026-12-08, discutée avec l'humain et relue par un relecteur à contexte neuf.

#### Intention

Aujourd'hui, `/deliver:prepare #N` se lance à la main, ticket par ticket, et ne touche jamais au board. On veut une étape de plus en amont du flux : l'humain pose un ticket brut dans une colonne « To be defined », la boucle lance la préparation toute seule, et l'humain n'intervient plus que pour répondre aux questions et relire le résultat.

- Questions ouvertes : le ticket reste dans « To be defined », les questions sont en commentaire. L'humain répond en commentaire (ou modifie le corps), et la boucle relance la préparation seule, jusqu'à ce qu'il ne reste plus de question.
- Plus de question : le ticket passe dans la colonne backlog. Un humain le relit et le passe, s'il le juge bon, dans la colonne `ready` (« To do »), ce qui lance la livraison comme aujourd'hui.

Ce changement revient sur une décision notée dans `docs/design.md` (section `/deliver:prepare`) : « Écartée : une colonne « à préparer » traitée par `deliver-tick` ». La raison de l'époque (le coût en configuration, setup, boucle et tests) est acceptée désormais.

#### Objectifs

- Poser un ticket dans « To be defined » suffit pour qu'il soit préparé, sans lancer de commande.
- Itérer par commentaires sur l'issue, sans autre geste : une réponse relance la préparation au passage suivant.
- Le passage en `ready` reste un geste humain, toujours. La boucle ne pose jamais un ticket préparé en `ready`.
- Un dépôt qui ne configure pas ces colonnes fonctionne exactement comme avant.

#### Hors périmètre

- Préparer un ticket posé ailleurs que dans « To be defined » (backlog, `ready`…) : rien ne change pour ces colonnes.
- Fusionner ou reprendre la logique de `/deliver:prepare` elle-même (analyse, format du ticket, questions) : elle est réutilisée telle quelle.
- Surveiller le backlog : un ticket qui y dort n'est jamais touché par la boucle.

#### À ne pas faire (en plus de `docs/design.md`)

- Passer un ticket en `ready` depuis la boucle ou depuis une préparation.
- Relancer en boucle une préparation qui échoue ou ne produit rien : chaque relance doit venir d'une activité humaine nouvelle (premier dépôt dans la colonne, commentaire, corps modifié, remise dans la colonne).
- Lancer une session de modèle pour décider s'il y a du nouveau : cette décision se prend en shell, dans le passage.
- Lancer une préparation dans l'arbre de travail du dépôt principal.

#### Approches

- **A. Session de préparation en arrière-plan, sur le modèle du tri de la mémoire (retenue).** Le passage décide en shell s'il y a lieu de préparer, puis lance `claude --bg` avec `/deliver:prepare --auto #N`, dans un worktree jetable détaché (voir « Session de préparation »). Réutilise le plafond, la détection de session bloquée, l'arrêt des sessions finies et les réglages de session (`--settings`).
- **B. Préparation synchrone dans le passage (`claude -p`).** Écartée : le passage resterait bloqué plusieurs minutes en tenant le verrou de la machine, et retarderait toutes les livraisons.
- **C. Préparation lancée comme une livraison, dans un worktree `deliver-<N>`.** Écartée : un worktree pour une commande qui ne modifie pas le dépôt, et `/deliver:prepare` refuse justement une issue qui a un worktree de livraison.

Choix de l'humain : A, avec relance automatique sur réponse (plutôt qu'un geste explicite de l'humain pour relancer), et la préparation dans un worktree jetable plutôt que dans le dépôt principal.

#### Conception

##### Configuration

- Deux rôles nouveaux dans `statuses`, **facultatifs mais liés** : `toDefine` (colonne « To be defined ») et `backlog`. Les deux ou aucun : `toDefine` sans `backlog` n'aurait pas où envoyer un ticket prêt, `backlog` seul ne sert à rien à la boucle. `deliver-config check` refuse un seul des deux.
- Mêmes règles que les autres rôles : chaîne non vide sans guillemet droit, et toutes les colonnes configurées distinctes (le message « les cinq colonnes doivent être distinctes » devient générique).
- `deliver-status --check` vérifie aussi ces deux colonnes quand elles sont configurées. `deliver-status <N> toDefine|backlog` les accepte comme les autres rôles.
- `/deliver:setup` (étape 3) présente les deux rôles comme facultatifs, explique le flux en une phrase, et propose les options existantes ou à créer, comme pour les autres. Clés dans `statuses`, après `done` : `toDefine`, `backlog`, seulement si configurées.

##### Balayage

`toDefine` rejoint les rôles actifs (`ACTIVE_ROLES` dans `lib/machine.sh`), quand il est configuré : le balayage dépose chaque issue ouverte de cette colonne dans l'inbox. `backlog` n'est pas balayé.

##### Tri d'une issue en `toDefine`

Pour chaque issue en `toDefine`, le passage regarde, dans cet ordre :

1. **Une session de préparation tourne** pour elle (voir « Session ») : rien, sauf si elle est bloquée (règle de session bloquée existante, `loop.stallMinutes`). Bloquée : arrêtée, l'issue passe en `needsHuman` avec un commentaire marqué `<!-- deliver:prepare-stalled -->` qui dit de la remettre dans « To be defined » pour relancer ; le repère de lancement (ci-dessous) est effacé. Compte rendu : `en préparation (session …)`. Le marqueur est propre à la préparation, jamais `<!-- deliver:stalled -->` : `/deliver:manual` prend un `stalled` pour une reprise de livraison et ne lit que les commentaires postés après lui, et `deliver-overview` l'afficherait comme un blocage de livraison (décision de conception).
2. **Un lancement précédent n'a rien produit** : le repère de lancement existe, aucune session ne tourne, et le corps n'a pas de marqueur `<!-- deliver:prepared … -->` dont `at` est postérieur ou égal à l'heure du repère. L'issue passe en `needsHuman` avec un commentaire marqué `<!-- deliver:prepare-failed -->` (préparation finie sans résultat, regarder `claude logs`, remettre dans « To be defined » pour relancer), et le repère est effacé. Ce garde-fou empêche de relancer à chaque passage une préparation qui échoue.
3. **Il y a du nouveau**, ce qui met une préparation en file (`prepare <N>`) :
   - pas de marqueur `<!-- deliver:prepared` en première ligne du corps (jamais préparée) ;
   - ou marqueur présent et empreinte du corps actuel différente de `sha` (corps modifié à la main), ou marqueur sans `sha` ;
   - ou au moins un commentaire qui compte (auteur `OWNER`, `MEMBER` ou `COLLABORATOR`, corps qui ne commence pas par `<!-- deliver:`) posté après `at` ;
   - ou un commentaire `<!-- deliver:prepare-stalled -->` ou `<!-- deliver:prepare-failed -->` posté après `at` (ou après le dernier commentaire `<!-- deliver:questions -->` quand il n'y a pas de marqueur) : l'humain a remis dans « To be defined » une issue dont la préparation a échoué, une relance est due même si la session avait déjà réécrit le corps. La préparation suivante réécrit le marqueur avec un `at` plus récent, ce qui éteint ce déclencheur ;
   - ou un repère de lancement qui contient `due` (laissé par l'arrêt d'urgence, voir « Session »).

   Une modification du corps compte quel que soit son auteur, même hors `OWNER`, `MEMBER`, `COLLABORATOR` : le corps est lu par la préparation de toute façon (la demande d'origine vient souvent d'un tiers), et savoir qui l'a modifié demanderait une requête de plus par issue et par passage. Risque accepté : un tiers qui modifie son issue en boucle relance une préparation à chaque modification (décision de conception, à noter dans le modèle de menace).
4. **Rien de nouveau** : compte rendu `à définir : <n> question(s) en attente` si le dernier commentaire `<!-- deliver:questions -->` est postérieur à `at` ou si la ligne « Préparation » du corps annonce des questions, sinon `à définir : préparée, rien de nouveau (à passer en <backlog> ou à commenter)`. Aucun lancement.

Ces règles reprennent celles de l'étape « Relance » de `/deliver:prepare`, en shell. Une seule lecture GitHub par issue et par passage : `gh issue view N --json body,comments` (même coût qu'une issue en revue). Le calcul de l'empreinte est le même que dans le skill (`tail -n +2 | tr -d '\r' | sed 's/[[:space:]]*$//' | grep -v '^$' | sha256sum | cut -c1-12`) : il devient une fonction de `lib/deliver.sh`, que le skill appelle aussi (`deliver-prepared sha <fichier>` ou équivalent, au choix du constructeur) pour qu'une seule définition existe.

Le repère de lancement : `~/.local/state/deliver/prepare/<owner>__<repo>__<N>` (en minuscules, comme l'inbox), contenant l'heure UTC du lancement, écrit au lancement, effacé quand l'issue sort de `toDefine` (vue par un passage) ou dans les cas 1 et 2. Un repère présent et un marqueur `at` plus récent : préparation aboutie, le repère est effacé.

##### Session de préparation

- Nom : `deliver-prepare <repo>#<N>` (dépôt sans propriétaire, comme les livraisons). Ce nom ne doit pas être pris pour une session de livraison par `issue_of_name` / `session_for` (une livraison de `#N` lancée plus tard ne doit pas croire qu'elle tourne déjà), ni l'inverse.
- **Worktree jetable** (choix de l'humain) : la préparation tourne dans un worktree détaché, `<dépôt principal>/.claude/worktrees/deliver-prepare-<N>`, créé par le passage juste avant le lancement (`git worktree add --detach <chemin> <branche par défaut distante à jour>`, sans `worktreeSetup` ni installation), et supprimé par le passage quand la session est arrêtée (finie, bloquée) ou que l'issue sort de `toDefine`. Raisons : la session lit des issues écrites par d'autres et tourne sans surveillance ; dans ce worktree, `hooks/guard.sh` s'applique tel quel (son filtre `deliver-*` le couvre), et l'arbre de travail de l'humain est hors d'atteinte ; elle lit aussi le code de la branche par défaut plutôt qu'une copie locale en cours de modification. Écarté : rester dans le dépôt principal avec un hook qui reconnaîtrait la session par une variable d'environnement, qui laissait une commande shell détournée écrire dans l'arbre de l'humain. Un worktree `deliver-prepare-<N>` déjà là au lancement (reste d'un plantage) est supprimé puis recréé.
- Ce nom de worktree ne doit pas passer pour une livraison : `worktree_issue`, `issue_of_session`, `active_of`, `deliver-clean` et `deliver-stop` lisent aujourd'hui le numéro après `deliver-` ; `prepare-<N>` n'est pas un numéro, et chacun doit le reconnaître comme une préparation de `#N` (place sous le plafond, arrêt, ménage), jamais comme la livraison de `#N` ni l'ignorer.
- Lancement, dans ce worktree : `claude --bg <options de session> -n "<nom>" --permission-mode auto --remote-control "<nom>" "/deliver:prepare --auto #N"`, avec les mêmes réglages de session que les livraisons (`prepare_session`, `--settings`), et les outils d'écriture de fichiers refusés (`--disallowedTools` sur `Edit`, `Write`, `NotebookEdit`) : la préparation n'écrit rien dans le dépôt.
- Plafond : une préparation compte pour une place sous le plafond global et sous celui du dépôt (`active_of`), comme le tri de la mémoire. File : les préparations passent après les lancements et les retouches de livraison du même dépôt dans le tour, plus petit numéro d'abord ; compte rendu `en attente (plafond)` sinon.
- Session finie (`state: done`) : arrêtée par la règle existante, qui libère sa place (son issue n'est ni `inProgress` ni `ready`).
- Arrêt d'urgence (`deliver-stop`, `--all`) : les sessions de préparation du dépôt sont arrêtées comme les livraisons ; leur issue garde sa colonne `toDefine`, sans commentaire, et son repère est réécrit avec `due`, pour que le premier passage après la reprise relance une préparation propre au lieu de la déclarer « sans résultat » ou de ne rien voir de nouveau.
- Le worktree d'une préparation arrêtée par l'arrêt d'urgence reste en place (l'arrêt ne supprime rien) ; le passage le recrée au lancement suivant.
- Ménage du repère : effacé quand un passage voit l'issue hors de `toDefine` (backlog, fermée…). La session de préparation finie d'une issue sortie de `toDefine` est arrêtée par la règle existante des sessions finies, qui doit reconnaître le nom `deliver-prepare` ; `deliver-stop` aussi (choix laissé au constructeur sur la façon).

##### `/deliver:prepare --auto`

Le skill gagne un argument `--auto`, utilisé par la boucle :

- Contrôle d'entrée en plus des refus actuels : l'issue doit être dans la colonne `toDefine` (`deliver-status --get`). Sinon, s'arrêter sans rien écrire (l'humain l'a déplacée entre-temps). Ce contrôle est refait juste avant d'écrire, comme celui d'aujourd'hui.
- Plus de question ouverte après l'écriture du ticket : `deliver-status N backlog`. Questions ouvertes : l'issue reste en `toDefine`, le commentaire de questions est posté comme aujourd'hui, avec une fin adaptée : « Réponds en commentaire : la préparation se relance seule. »
- « Rien de nouveau » ne devrait pas arriver (le passage ne lance que s'il y a du nouveau) ; s'il arrive, rien n'est réécrit ni reposté, et l'issue garde sa colonne.
- Les commentaires des auteurs hors `OWNER`, `MEMBER`, `COLLABORATOR` sont filtrés dans la commande `gh … --jq` elle-même, pour que la session en arrière-plan ne lise jamais leur texte (injection de prompt). En mode manuel, ils restent signalés dans la ligne de fin comme aujourd'hui.
- Aucune ligne de fin dans une conversation : la session s'arrête.
- La règle « lecture seule du dépôt, pas de worktree » devient « lecture seule » : en `--auto`, le skill lit le code dans le worktree jetable où il tourne. Son refus d'une issue qui a un worktree de livraison vise toujours le seul `deliver-<N>`, jamais `deliver-prepare-<N>`.

Sans `--auto`, le comportement reste celui d'aujourd'hui, à une exception près : une issue qui est dans la colonne `toDefine` est traitée comme avec `--auto` pour le board (passage en backlog sans question), pour que le résultat ne dépende pas de qui a lancé la préparation. Le refus actuel des colonnes `ready` et `inProgress` est inchangé.

##### Vue d'ensemble et documentation

- `/deliver:status` (`deliver-overview`) reprend les nouvelles lignes du compte rendu sans logique propre, comme aujourd'hui.
- `README.md` : clés `statuses.toDefine` et `statuses.backlog` (facultatives, liées), le flux en une phrase, `deliver-status` qui accepte les deux rôles.
- `docs/design.md` : lignes du tableau des colonnes (`toDefine` posé par l'humain, `backlog` posé par la préparation), règles du tri ci-dessus, session de préparation dans « Orchestration » et « Arrêt d'urgence », section `/deliver:prepare` mise à jour (la phrase « Écartée » disparaît, `--auto` décrit), menace : la préparation lit des issues écrites par d'autres, d'où le worktree jetable sous `guard.sh`, le refus des outils d'écriture, le filtrage des commentaires, et le risque accepté des relances par modification du corps.
- `skills/prepare/SKILL.md`, `skills/setup/SKILL.md` : comme décrit plus haut. `skills/auto/SKILL.md` si son texte énumère les colonnes.

##### Tests

Shell, avec les stubs existants : `config_test` (rôles liés, distincts, absents), `status_test` (`--check` avec et sans ces colonnes, pose de `toDefine` et `backlog`), `tick_test` (chacun des cas 1 à 4, repère de lancement, plafond, nom de session non confondu avec une livraison, dépôt sans ces rôles inchangé), worktree jetable créé au lancement, recréé s'il traîne, supprimé à l'arrêt et à la sortie de `toDefine`, jamais compté comme la livraison de `#N`), `clean_test` (ménage des worktrees `deliver-prepare-*`), `guard_test` (le hook s'applique dans `deliver-prepare-<N>`), `stop_test` (préparation arrêtée, colonne gardée, repère réécrit avec `due`, worktree laissé), et un test de la fonction d'empreinte (mêmes valeurs que la commande du skill, retours chariot et espaces de fin ignorés).

#### Laissé au constructeur

- Le nom et la forme exacte de la commande qui expose l'empreinte au skill.
- Le texte exact des commentaires `<!-- deliver:prepare-failed -->` et `<!-- deliver:stalled -->` d'une préparation, et des lignes du compte rendu, dans le ton des existants.
- Le découpage en commits et l'ordre des tâches.
