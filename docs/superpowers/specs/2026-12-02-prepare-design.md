# `/deliver:prepare` : préparer une issue avant livraison

## Intention

Une issue posée en « prête » doit pouvoir être livrée par `/deliver:manual` ou `/deliver:auto` sans pause ni question en cours de route. `/deliver:prepare #N` réécrit l'issue avec tout ce dont la livraison a besoin, et pose dans un commentaire de l'issue les questions dont seul l'humain a la réponse.

## Objectifs

- Un corps d'issue structuré : Contexte, Proposition (fonctionnelle et technique), Acceptance criteria en cases à cocher.
- Les éléments manquants deviennent des questions dans un commentaire de l'issue, jamais dans la conversation.
- La commande se relance après les réponses et les intègre au ticket.

## Hors périmètre

- Pas d'intégration à la boucle : ni colonne « à préparer », ni lancement par `deliver-tick`.
- Le board n'est pas modifié : passer l'issue en `ready` reste un geste humain, car la livraison partirait aussitôt.
- Pas de code, pas de worktree, pas de branche : lecture seule du dépôt.

## À ne pas faire

- Perdre le texte d'origine de l'humain.
- Poster un commentaire sans marqueur `<!-- deliver:… -->` (la boucle le prendrait pour une demande de retouche).

## Approches

- **A. Commande manuelle seule** (retenue par l'utilisateur) : l'humain lance `/deliver:prepare #N`, réécrit le corps, poste les questions, ne touche pas au board ; on relance après les réponses.
- **B. Intégrée à la boucle** : une colonne « à préparer » que `deliver-tick` traite, avec passage en `needsHuman` puis `ready`. Écartée : plus automatique, mais touche la configuration, `/deliver:setup`, `deliver-tick` et leurs tests.

## Conception

Nouveau skill `skills/prepare/SKILL.md`, `disable-model-invocation: true`, argument `<#issue | URL>`. Une demande libre sans issue est refusée.

1. `deliver-config check` (il faut `conventions`) ; échec : renvoyer vers `/deliver:setup`.
2. `gh issue view N --json body,comments` avec l'auteur et son association. Un corps qui commence par `<!-- deliver:prepared -->` signale une relance : la demande d'origine se relit dans son bloc `<details>`, les réponses sont les commentaires `OWNER`, `MEMBER` ou `COLLABORATOR` postés après le dernier `<!-- deliver:questions -->`.
3. Lire les fichiers de `conventions` du sujet et le code concerné, dans le dépôt principal, en lecture seule. Estimer la taille avec les critères S/M/L de `/deliver:manual`.
4. Tri des inconnues : une question qui change ce qui sera construit sans réponse défendable dans l'issue ou le code part en commentaire ; une question qui a une recommandation devient une **hypothèse** écrite dans le ticket, que l'humain corrige en commentaire s'il le faut.
5. `gh issue edit N --body-file <fichier du scratchpad>`, corps ci-dessous. Une relance réécrit tout le corps, mais recopie le bloc « Demande d'origine » tel quel.
6. Questions restantes : `gh issue comment N --body-file`, corps qui commence par `<!-- deliver:questions -->`, questions lettrées (A, B, C), chacune avec ses options et la recommandée si l'une se défend, dernière ligne « Réponds en commentaire puis relance `/deliver:prepare #N`. ». Une relance qui laisse des questions ouvertes poste un nouveau commentaire, avec seulement celles qui restent.
7. Fin : une ligne dans la conversation, « #N prête : passe-la en <colonne ready> » ou « #N : 2 questions en attente sur l'issue », avec le lien.

Corps de l'issue :

```markdown
<!-- deliver:prepared -->
**Préparation** : prête à livrer · taille M
<!-- ou : 2 questions en attente (voir le dernier commentaire) · taille M -->

## Contexte
- **Besoin** : …
- **Aujourd'hui** : … (`chemin:ligne`)
- **Hors périmètre** : …
- **Hypothèses** : … (si c'est faux : …)

## Proposition
### Fonctionnelle
- parcours, règles métier, cas limites, textes d'interface

### Technique
- parties touchées, contrats (route, schéma, migration, événement), approche retenue et alternative écartée

## Acceptance criteria
- [ ] Étant donné …, quand …, alors …
- [ ] Documentation à jour

<details><summary>Demande d'origine</summary>

…texte d'origine, tel quel…

</details>
```

Côté `/deliver:manual` :

- Étape 2 : une issue `<!-- deliver:prepared -->` sert de base au cadrage. Sa taille et ses hypothèses sont reprises, revues seulement si le code les contredit.
- Étape 7 : chaque acceptance criterion est vérifié.
- Étape 8 : le « Test plan » de la PR reprend les acceptance criteria, cochés quand ils sont vérifiés, non cochés sinon avec la raison.

Documentation : `README.md` (commandes), `docs/design.md` (section `/deliver:prepare`, nouveaux marqueurs `prepared` et `questions` dans « À ne pas faire »), version du plugin passée en 0.3.0.

## Laissé au builder

Les formulations exactes du skill, sur le ton des skills existants.
