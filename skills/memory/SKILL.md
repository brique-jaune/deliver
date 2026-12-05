---
name: memory
description: Trie la mémoire que les livraisons de deliver partagent sur le dépôt courant (leçons notées par /deliver:manual) : fusionne les doublons, retire ce qui est périmé ou déjà écrit ailleurs, ramène chaque note à des pointeurs, et propose de faire passer les leçons stables dans les conventions du dépôt. Ne modifie jamais le dépôt.
argument-hint: "[--auto]"
disable-model-invocation: true
---

# /deliver:memory

Entrée : `$ARGUMENTS`

Sortie attendue : une mémoire des livraisons plus courte et juste, et, s'il y en a, des propositions de leçons à faire passer dans les conventions du dépôt. Conception : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`.

`--auto` en tête de l'entrée : la session est lancée par la boucle de `/deliver:auto` (session `deliver memory`, dans le dépôt principal), sans humain. Aucune question ni attente : chaque changement de la mémoire s'applique sur sa recommandation, et les propositions pour les conventions s'enregistrent pour l'humain (étape 5). Sans `--auto`, tout se passe dans la conversation.

## Règles

- **La mémoire passe toujours par `deliver-memory`** (`index`, `show`, `write`, `remove`, `proposals`, `tidied`), jamais par une écriture directe dans son dossier.
- **Lecture seule du dépôt** : aucun fichier écrit, aucun commit, aucune branche, aucun worktree ; le board et les issues ne sont pas touchés. Une leçon à faire passer dans les conventions est une proposition : l'humain la livre (issue, `/deliver:manual`).
- **Ne garder que ce qu'on ne peut pas relire ailleurs** : une note qui recopie le code, une convention, le README, une issue ou une PR se réduit à son pointeur (`chemin:ligne`, `#N`, PR, commande) ou disparaît. Une note est un indice, jamais une source de vérité.
- Textes en français.

## 1. Entrée

1. `deliver-config check`. Un échec : s'arrêter en relayant son message et en disant de lancer `/deliver:setup`.
2. `deliver-memory index` et `deliver-memory proposals` (propositions d'un tri précédent, pas encore reprises). Les deux vides : `deliver-memory tidied`, puis « Mémoire vide, rien à trier. » et fin. Index vide mais propositions en attente : passer directement à l'étape 5 avec elles.
3. `deliver-memory show <nom>…` avec tous les noms de l'index.
4. Ce que le dépôt dit déjà : `git fetch origin`, puis les fichiers de `deliver-config get '.conventions[]'` et le README, lus sur `origin/main` (`git show origin/main:<chemin>`), et, pour chaque pointeur d'une note, sa cible sur `origin/main` (`git show`, `git grep`) ou sur GitHub (`gh issue view`, `gh pr view`).

## 2. Décider, note par note

Pour chaque note, une seule issue, avec sa raison :

- **garder** : vraie, utile à une prochaine livraison, absente d'ailleurs ;
- **réécrire** : vraie mais trop longue, floue ou recopiée : ramenée à son résumé et à ses pointeurs ;
- **fusionner** : même sujet qu'une autre note (doublon, même piège vu par deux livraisons) : une seule note, sous le nom le plus parlant, qui garde les pointeurs des deux ;
- **retirer** : périmée (fichier, commande ou comportement disparus d'`origin/main`, piège corrigé), démentie par le code, ou déjà écrite dans les conventions, le README ou le code (y compris par une proposition reprise depuis).

Puis repérer les motifs d'une note à l'autre : une même leçon revenue d'une livraison à l'autre, un retour de revue récurrent, une convention implicite que plusieurs notes supposent. Une leçon **stable** (vraie sur `origin/main`, utile à toute livraison du sujet, vue au moins deux fois ou confirmée par le code) devient une proposition pour les conventions : le fichier de `conventions` qui doit la porter, et le texte à y ajouter, court, dans le ton du fichier. La note reste jusqu'à ce que le texte soit dans les conventions : le tri suivant la retirera alors comme « déjà écrite ».

## 3. Validation (sans `--auto`)

Montrer en une fois : chaque note avec sa décision et sa raison, puis chaque proposition pour les conventions (fichier, texte). Une seule question, aux options lettrées : A. appliquer tout (recommandé) · B. appliquer en écartant certaines décisions (les nommer) · C. ne rien changer. En `--auto` : appliquer tout, sans question.

## 4. Appliquer

Chaque note réécrite ou fusionnée s'écrit dans un fichier du scratchpad de la session, première ligne le résumé (150 caractères au plus, note de 1 500 octets au plus), puis `deliver-memory write <nom> <fichier>` ; les notes retirées ou absorbées par une fusion, `deliver-memory remove <nom>…`. Écrire avant de retirer, pour ne rien perdre si une commande échoue. Une commande en échec : la relayer, ne pas réessayer en boucle.

## 5. Propositions pour les conventions

Le fichier des propositions se réécrit entier, une ligne `- ` par proposition : `- <fichier de conventions> : <texte proposé> (notes <nom>…)`, propositions précédentes encore valables comprises, celles qui sont reprises dans les conventions ou devenues fausses retirées. `deliver-memory proposals <fichier>` ; aucune proposition : un fichier vide, qui vide les précédentes.

Sans `--auto`, l'humain décide de chacune dans la conversation : la reprendre (la livrer par une issue ou `/deliver:manual "<demande>"`, dont la commande est donnée prête à copier) ou l'écarter, qui la retire du fichier. En `--auto`, la boucle signale leur nombre à la fin du tri (`deliver-tick`), et elles attendent le prochain `/deliver:memory` lancé à la main.

## 6. Fin

`deliver-memory tidied`, puis un résumé court : notes gardées, réécrites, fusionnées, retirées (chacune avec sa raison en quelques mots), propositions pour les conventions, et la taille de l'index (`deliver-memory index`, nombre de notes sur 30).
