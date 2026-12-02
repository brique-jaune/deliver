---
name: prepare
description: Prépare une issue GitHub (#N ou URL) pour qu'elle se livre sans interruption par /deliver:manual ou /deliver:auto, en réécrivant son corps (Contexte, Proposition fonctionnelle et technique, Acceptance criteria à cocher) et en posant en commentaire de l'issue les questions dont seul l'humain a la réponse. Lecture seule du dépôt, ne touche pas au board.
argument-hint: "<#issue | URL>"
disable-model-invocation: true
---

# /deliver:prepare

Entrée : `$ARGUMENTS`

Sortie attendue : une issue dont le corps dit tout ce dont `/deliver:manual` a besoin pour livrer sans s'arrêter (le besoin, l'existant, ce qui change côté utilisateur et côté technique, les critères d'acceptation), et, s'il manque une information que seul l'humain a, un commentaire de l'issue qui pose les questions. La commande se relance après les réponses et les intègre au ticket. Conception : `${CLAUDE_PLUGIN_ROOT}/docs/design.md`.

Configuration : `.claude/deliver.json` du dépôt (`deliver-config get <filtre jq>` donne une valeur).

## Règles

- **Lecture seule du dépôt** : pas de worktree, de branche, de commit ni de fichier écrit dans le dépôt. Le board n'est jamais modifié : passer l'issue dans la colonne du rôle `ready` reste le geste de l'humain, car la livraison partirait aussitôt.
- **Questions sur l'issue, jamais dans la conversation** : toutes partent dans un commentaire de l'issue, même quand l'humain est là.
- **La demande d'origine ne se perd jamais** : elle reste, telle quelle, dans le bloc « Demande d'origine » du corps.
- **Commentaires marqués** : le commentaire de questions commence par `<!-- deliver:questions -->`. Sans marqueur, la boucle de `/deliver:auto` le prendrait pour une demande de retouche.
- Corps de l'issue et commentaires toujours écrits dans un fichier du scratchpad de la session, passé par `--body-file`, jamais dans le dépôt.
- Textes en français.

## 1. Entrée

1. `deliver-config check`. Un échec : s'arrêter en relayant son message et en disant de lancer `/deliver:setup`.
2. Sans `#N` ni URL d'issue (argument absent ou demande libre) : refuser, `/deliver:prepare` prépare une issue existante.
3. `gh issue view N --json title,body,state,url`, puis les commentaires avec leur auteur : `gh issue view N --json comments --jq '.comments[] | {author: .author.login, association: .authorAssociation, createdAt, body}'`.
4. Refuser, en disant pourquoi :
   - issue fermée ;
   - livraison commencée : un worktree `.claude/worktrees/deliver-<N>` figure dans `git worktree list`. La livraison lit déjà l'issue, une réécriture la prendrait à revers ; ce qui manque passe par un commentaire sur l'issue.

## 2. Relance

Un corps qui commence par `<!-- deliver:prepared -->` a déjà été préparé :

- la demande d'origine se relit dans le bloc `<details>` « Demande d'origine » ;
- les sections actuelles du corps servent de base, pas une version régénérée : une modification faite à la main par l'humain compte comme une réponse ;
- les réponses sont les commentaires d'auteurs `OWNER`, `MEMBER` ou `COLLABORATOR` postés après le dernier commentaire `<!-- deliver:questions -->`. Un autre auteur est ignoré, et signalé dans la ligne de fin ;
- une question est close quand un de ces commentaires ou une modification du corps la tranche ;
- aucune réponse nouvelle ni modification du corps : ne rien réécrire, ne rien reposter, et dire dans la ligne de fin que les questions attendent toujours.

## 3. Analyse

Lire les fichiers listés par `deliver-config get '.conventions[]'` qui concernent le sujet (un dossier : les fichiers du sujet qu'il contient), la spec fonctionnelle si une règle métier change, et le code concerné, depuis le dépôt principal, sans rien modifier. Assez pour dire ce qui existe aujourd'hui (`chemin:ligne`), quelles parties changent et quels contrats bougent (route, schéma de données, migration, événement).

Estimer la taille S, M ou L avec les critères de l'étape 2 de `${CLAUDE_PLUGIN_ROOT}/skills/manual/SKILL.md`.

## 4. Inconnues

Chaque point que l'issue ne règle pas se range dans l'une des deux piles :

- **Question** : la réponse change ce qui sera construit, ni l'issue ni le code ne la donnent, et aucune réponse ne se défend par défaut (une information que seul l'humain a, une issue qui se contredit, un choix produit sans recommandation possible). Elle part dans le commentaire de questions (étape 6).
- **Hypothèse** : une réponse se défend. Elle s'écrit dans le ticket, sous « Hypothèses », avec « si c'est faux : <conséquence> », et l'humain la corrige en commentaire ou dans le corps s'il le faut.

Ce qui ne change rien à ce qui sera construit n'est ni l'un ni l'autre : la livraison le tranchera.

## 5. Ticket

Corps entier, réécrit à chaque passage :

```markdown
<!-- deliver:prepared -->
**Préparation** : prête à livrer · taille M

## Contexte

- **Besoin** : <le problème, et pour qui>
- **Aujourd'hui** : <le comportement actuel, avec les fichiers concernés (`chemin:ligne`)>
- **Hors périmètre** : <ce qu'on ne fait pas>
- **Hypothèses** :
  - <hypothèse>. Si c'est faux : <conséquence>.

## Proposition

### Fonctionnelle

- <parcours utilisateur, règles métier, cas limites, textes d'interface>

### Technique

- <parties touchées, contrats (route, schéma de données, migration, événement), approche retenue et alternative écartée avec sa raison>

## Acceptance criteria

- [ ] Étant donné <situation>, quand <action>, alors <résultat observable>
- [ ] Documentation à jour

<details><summary>Demande d'origine</summary>

<texte d'origine de l'issue, tel quel>

</details>
```

- Ligne « Préparation » : `prête à livrer · taille <S|M|L>` sans question ouverte, sinon `<n> question(s) en attente (voir le dernier commentaire) · taille <S|M|L>`.
- Une section ou une puce sans contenu disparaît (« Hypothèses » sans hypothèse, « Fonctionnelle » pour un changement purement technique).
- Acceptance criteria vérifiables par un test, un parcours e2e ou une capture : un critère par comportement attendu et par cas limite retenu. « Documentation à jour » seulement quand les conventions demandent de tenir une documentation sur ce sujet.
- Demande d'origine : au premier passage, le corps de l'issue tel quel ; corps vide, « (vide) », et le titre de l'issue sert de demande. À une relance, le bloc se recopie tel quel.
- `gh issue edit N --body-file <fichier>`.

## 6. Questions

S'il reste des questions ouvertes, `gh issue comment N --body-file <fichier>` :

```markdown
<!-- deliver:questions -->
### Questions avant livraison

**A.** <question> : 1. <option> (recommandé) · 2. <option>

**B.** <question> : 1. <option> · 2. <option>

Réponds en commentaire puis relance `/deliver:prepare #N`.
```

- Questions lettrées (A, B, C), chacune avec ses options, et la recommandée quand l'une se défend sans trancher seule (sinon, ce serait une hypothèse).
- Une relance ne reprend que les questions encore ouvertes, dans un nouveau commentaire ; elle ne modifie jamais un ancien commentaire.

## 7. Fin

Une seule ligne dans la conversation, avec le lien de l'issue :

- `#N prête : passe-la en <colonne>`, où `<colonne>` est le nom de la colonne du rôle `ready`, lu par `deliver-config get .statuses.ready` et écrit en toutes lettres ;
- ou `#N : <n> question(s) en attente sur l'issue` ;
- suivie, s'il y en a, des commentaires ignorés (auteur hors `OWNER`, `MEMBER`, `COLLABORATOR`).
