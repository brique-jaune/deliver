# Suivi sur l'issue

Fichier de `/deliver:manual` (suivi sur l'issue), lu à l'étape 1, avant le premier commentaire de suivi. Les règles permanentes et le mode `--auto` de `${CLAUDE_PLUGIN_ROOT}/skills/manual/SKILL.md` s'appliquent.


Avec une issue en entrée (manuel ou `--auto`), l'issue porte trois sortes de commentaires de `/deliver:manual` :

1. **Le commentaire de suivi**, créé à l'entrée et réécrit à chaque étape, pour qu'on sache sur l'issue exactement où en est la livraison. Toujours par `deliver-progress N <fichier>` (corps entier dans un fichier du scratchpad de la session, jamais dans le dépôt) : le script ajoute le marqueur `<!-- deliver:progress -->` et l'heure de mise à jour, crée le commentaire la première fois et modifie ensuite toujours le même, reprises comprises. **Ne jamais écrire soi-même une heure nouvelle** (la session n'a pas d'horloge, une heure tapée est inventée) : chaque heure qui change à cette mise à jour (« démarrée à », début ou fin d'une étape) s'écrit `{{heure}}`, que le script remplace par l'heure réelle (heure de Paris). Il affiche l'heure écrite (`suivi de #N à jour (HH:MM)`) : la reporter telle quelle dans le corps gardé pour les mises à jour suivantes, à la place des `{{heure}}`. Les heures déjà écrites se recopient, jamais ne se corrigent ni ne s'estiment.
2. **Le commentaire de test E2E**, à la fin de l'étape 7 (voir l'étape 7, `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/7-test-e2e.md`) : un nouveau à chaque passage de l'étape, jamais une modification d'un ancien.
3. **Le commentaire de rapport**, à l'étape 10 seulement.

Corps du commentaire de suivi, en français, toujours entier (chaque mise à jour réécrit tout) :

```markdown
### Suivi de la livraison

**Où j'en suis** : étape 4/10, Code, en cours : serveur fini, client en cours

Taille M · PR #76 · démarrée à 14:05

**Ce que je fais**

<récap en quelques lignes : à l'entrée, ce que demande l'issue ; dès le cadrage, ce qui change pour l'utilisateur puis côté technique, et ce qui reste hors périmètre ; mis à jour si le périmètre change>

**Étapes**

- ✓ 1. Entrée (14:05 → 14:08)
- ✓ 2. Cadrage et taille (14:08 → 14:20) : taille M, plan dans docs/superpowers/plans/…
- – 3. Maquette (sautée)
- ▶ 4. Code (depuis 14:20) : serveur fini, client en cours
- ○ 5. Relecture
- ○ 6. Documentation
- ○ 7. Test E2E
- ○ 8. Vérification finale
- ○ 9. PR
- ○ 10. Rapport

**Relecture**

- ✓ ~~[majeur] Verrou manquant~~ · corrigé
- • [mineur] Nom peu clair · à corriger
- – [mineur] Test redondant · écarté

**Test E2E** : 4/5 conformes, 1 corrigé puis conforme, 1 tour sur 2 · <lien du commentaire de test E2E>

**PR** : <lien de la PR>

**Questions en attente**

- <question> : A. <option> (recommandé) · B. <option>
```

- Marques des étapes : ○ à venir, ▶ en cours, ◆ attend une réponse, ✓ faite, – sautée, ✗ bloquée. La note d'une étape dit sa sous-tâche en cours (« serveur fini, client en cours ») ; « Où j'en suis » reprend l'étape ouverte et sa note.
- Tours de correction : à l'étape 7, la note commence par le passage en cours, « premier passage », puis « tour 1/2 » ou « tour 2/2 » dès qu'une correction ouvre un tour (« ▶ 7. Test E2E (depuis 15:02) : tour 2/2, rejeu de AC2 »). Une fois l'étape close, le nombre de tours faits va dans le bloc « Test E2E » (« 1 tour sur 2 », ou « sans tour » si tout était conforme au premier passage), plus dans la note. À l'étape 8, la comparaison visuelle suit la même règle avec son propre compteur (« comparaison visuelle, tour 1/2 »).
- Les blocs « Relecture », « Test E2E », « Défauts connus », « PR » et « Questions en attente » n'apparaissent qu'une fois qu'ils ont un contenu : points de relecture dès l'étape 5 (criticité, titre, état, rayés une fois corrigés), bilan (conformes, corrigés, non conformes, non testés, tours faits), défauts connus que laisse le plafond de tours (un par ligne), et lien du dernier commentaire de test E2E dès l'étape 7, lien de la PR dès l'étape 9, questions seulement pendant une attente (validation, maquette, blocage, pause).
- Reprise : partir du commentaire de suivi existant (lu avec les commentaires de l'issue à l'étape 1), en gardant les heures des étapes déjà faites (une heure qui manque reste absente, jamais devinée). Un ancien suivi se réécrit sur ce modèle à 10 étapes : l'étape « CI » et le bloc « **CI** » disparaissent s'il y en a, l'étape « Test E2E » s'insère en 7 (à venir, ou sautée si la PR est déjà ouverte et que la reprise ne touche aucun critère, ou si le dépôt l'a désactivée, voir l'étape 7, `${CLAUDE_PLUGIN_ROOT}/skills/manual/etapes/7-test-e2e.md`), les étapes suivantes se décalent jusqu'à « Rapport » en 10.
