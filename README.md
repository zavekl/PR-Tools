# PR Tools

**Les merge requests GitLab qui te concernent, dans un widget natif en haut à droite du Mac.**

PR Tools rassemble les demandes de review et les MR qui te sont assignées. Il peut aussi préparer une review ou traiter des retours avec GitHub Copilot CLI dans un worktree Git dédié.

## Démarrage rapide

**Prérequis** · macOS 14 ou ultérieur, Xcode 16 ou ultérieur avec Swift 6, et Git pour les traitements. Le mode démonstration fonctionne sans compte GitLab ou Copilot.

1. Clone ce dépôt et ouvre `PRTools.xcodeproj` dans Xcode.
2. Sélectionne le schéma **PRTools** et la destination **My Mac**, puis lance l’app avec **⌘R**.
3. Clique sur la capsule en haut à droite, sur l’icône **PR Tools** dans la barre des menus, ou utilise **⌃⇧M** pour ouvrir le panneau.
4. Pour essayer le parcours Terminal, clique sur **Chat** sur la MR de démonstration qui affiche **Question en attente**. Saisis une réponse fictive.

Tu peux choisir l’écran, régler l’opacité du fond de **0 à 100 %** et changer le raccourci global dans **Réglages**. Si macOS refuse d’enregistrer le raccourci, les réglages affichent l’erreur et proposent **⌃⌥M** et **⌘⌃M** comme alternatives. Le chevron à gauche de la capsule et le menu permettent aussi d’ouvrir le panneau. Le bouton d’épingle garde le panneau ouvert par défaut. Un repli explicite avec le raccourci reste possible.

## Lire le panneau

Les sections **À relire** et **Mes MR** sont empilées. Les brouillons apparaissent dans **Drafts**, en dessous. Clique sur un en-tête pour déplier ou replier cette section. La capsule repliée résume les MR actives. Chaque carte indique le projet, le numéro de la MR et son état. **↗** ouvre la MR dans GitLab.

PR Tools actualise GitLab au démarrage, puis toutes les cinq minutes après le dernier rafraîchissement. Le bouton **↻** lance une actualisation immédiate.

| État | Couleur | Ce qu’il indique |
| --- | --- | --- |
| À faire | Ambre | Une review ou des retours demandent une intervention. |
| En cours | Bleu | Copilot travaille sur la MR. |
| Question en attente | Rouge | Copilot attend une réponse. Le bouton **Chat** est visible sur la carte et dans la capsule. |
| Retour envoyé | Vert sauge | Le reviewer a envoyé son retour et attend un correctif. |
| À toi de vérifier | Prune | Un correctif ou un résultat local est prêt à être vérifié. |
| À valider dans GitLab | Vert menthe | La première review automatique est terminée. Clique sur la carte pour valider la MR toi-même. |
| Modifications demandées | Terracotta | Le retour est publié et GitLab a confirmé la demande de modifications. |
| En attente | Gris | Aucune action n’est attendue à ce stade. |

Le halo pulse autour du panneau et de la capsule. Il est rouge si une question est en attente, vert si une MR est prête à être validée, orange pour une nouvelle demande de review ou des retours à traiter dans **Mes MR**, et bleu pendant un traitement. Il reste fixe lorsque macOS est réglé sur **Réduire les animations**.

## Installer les CLI et connecter tes comptes

### GitLab pour afficher les MR

Installe [GitLab CLI](https://docs.gitlab.com/cli/) et connecte-toi au compte qui voit tes MR. Remplace `gitlab.example.com` par le nom de ton instance, ou utilise `gitlab.com`.

```sh
brew install glab
glab auth login --hostname gitlab.example.com
glab auth status --hostname gitlab.example.com
```

Dans **Réglages → GitLab**, saisis l’adresse HTTPS de la même instance et clique sur **Utiliser ma connexion glab**. Tu peux aussi utiliser **Enregistrer et connecter** avec un jeton disposant de la portée `read_api` pour la lecture.

### GitHub Copilot pour les revues et les corrections

Installe [GitHub Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/install-copilot-cli) et connecte-toi au compte qui possède l’accès Copilot.

```sh
brew install --cask copilot-cli
copilot login
```

Si ton compte est sur une instance GitHub Enterprise Cloud distincte, remplace la commande de connexion par celle ci-dessous et renseigne ce même hôte dans **Réglages → Copilot CLI → Hôte GitHub Enterprise**. Autorise la connexion dans le navigateur indiqué par la CLI. [Authentification Copilot CLI](https://docs.github.com/en/copilot/how-tos/copilot-cli/set-up-copilot-cli/authenticate-copilot-cli)

```sh
copilot login --host https://entreprise.ghe.com --device-code
```

Si PR Tools ne détecte pas Copilot, indique le chemin renvoyé par `command -v copilot` dans **Réglages → Copilot CLI**, puis clique sur **Vérifier la CLI**.

### Associer les dépôts locaux

1. Dans **Réglages → Dépôts Git**, associe chaque projet à son clone local. Le chemin reste modifiable même si le projet n’a plus de MR ouverte. Le remote `origin` doit correspondre au projet. La récupération des révisions utilise les identifiants Git habituels de ce clone.
2. En mode **Manuel**, clique dans **À relire** pour lancer une review ou dans **Mes MR** pour traiter les retours. Si tu as les deux rôles, la carte te propose de choisir. Pour utiliser **Autopilot**, active-le dans l’en-tête et autorise la première review automatique sur les dépôts voulus dans les réglages.

| Rôle GitLab | Modèle | Travail préparé |
| --- | --- | --- |
| Reviewer | GPT‑6.1 Terra, effort `high` | Récupère la révision et la branche cible depuis GitLab, puis analyse le diff dans un nouveau worktree. |
| Assigné | GPT‑6.1 Sol, effort `medium` | Traite les retours des commentaires et des discussions ouvertes. En cas d’ambiguïté, Copilot attend ta réponse via **Chat** puis reprend dans le même worktree. |

L’Autopilot lance une seule review par MR où tu es reviewer. S’il trouve des problèmes bloquants, il publie le commentaire et demande des modifications. Le blocage requiert une instance et un compte GitLab qui prennent en charge cette action, ainsi qu’une authentification autorisant l’écriture, par exemple un jeton GitLab avec la portée `api`. L’approbation et la fusion sont manuelles.

Les modèles dépendent de la version de la CLI et du compte Copilot. Les retours des MR assignées se traitent en mode Manuel. Les résultats se consultent depuis le menu contextuel de la carte. Pour un retour envoyé directement dans GitLab, **Marquer le retour comme envoyé** est également disponible dans ce menu.

## Confidentialité

- Si tu saisis un jeton, PR Tools le conserve dans le **Trousseau macOS**. Avec glab, la CLI utilise sa connexion existante. PR Tools contacte l’instance configurée pour lire les MR et leurs discussions.
- Les chemins des clones, les préférences et l’état des traitements restent dans les données locales de l’app. Les comptes rendus, les scripts de reprise et les worktrees sont conservés dans le dossier utilisateur **Application Support → PR Tools → jobs**.
- Lors d’un traitement, GitHub Copilot CLI peut envoyer le prompt, les extraits de code et le contenu des discussions nécessaires à GitHub Copilot. Vérifie que le dépôt et ses données sont autorisés pour cet usage selon les règles de ton organisation.
- La démonstration utilise uniquement des MR fictives. Pour un rapport de bug, retire les titres de MR, chemins, identifiants et extraits de code internes avant de partager un journal.

## Développement

Le projet utilise **SwiftUI** pour l’interface et **AppKit** pour le panneau flottant. L’application n’a pas de dépendance Swift externe.

```sh
xcodebuild -project PRTools.xcodeproj -scheme PRTools -configuration Debug -destination 'platform=macOS' build
```

| Fichier | Responsabilité |
| --- | --- |
| `PRToolsApp.swift` | Barre des menus, panneau flottant et raccourci global |
| `WidgetView.swift` | Capsule, cartes et états du halo |
| `WidgetModel.swift` | Synchronisation MR, suivi local et file Autopilot |
| `GitLab.swift` | Client API et stockage du jeton dans le trousseau |
| `Execution.swift` | Worktrees, Copilot CLI et reprise dans Terminal |
