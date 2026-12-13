# Mon Patrimoine

Application Mac personnelle de suivi de patrimoine (comptes, investissements, dépenses, fiscalité, projection, assistant IA).

## Sécurité

- **Aucune donnée personnelle dans ce dépôt.** Les données restent uniquement sur le Mac, dans
  `~/Library/Application Support/MonPatrimoine/` (fichiers lisibles par l'utilisateur seul, droits 600/700).
- **La page n'a aucun accès à internet** : l'app bloque au niveau de WebKit toute requête http(s)/websocket.
  Même une version modifiée de `index.html` ne pourrait pas envoyer les données ailleurs.
- La clé API Anthropic est stockée sur le Mac (droits 600), jamais dans la page ; seul le code natif appelle `api.anthropic.com`.
- Les mises à jour de l'interface sont téléchargées en HTTPS depuis ce dépôt. Une mise à jour de la partie Mac
  n'est jamais appliquée sans confirmation.
- Les liens externes demandent une confirmation avant de s'ouvrir.

## Installation

Télécharger le dépôt (Code → Download ZIP), puis double-cliquer (clic droit → Ouvrir) sur
`mac/Installer Mon Patrimoine.command`. Ensuite, l'app se met à jour toute seule.
