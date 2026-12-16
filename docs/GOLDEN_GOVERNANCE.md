# Méthode de développement et livraison

La méthode unique est le [document 00 existant](https://docs.google.com/document/d/1iRZdYUp1jPZxN0AvWhUSgLiF34Y-JWd2/edit), mis à jour sur décision utilisateur du 16 décembre 2026. GOLDEN conserve seul l'autorité fonctionnelle.

Les anciens contrôleurs de dossier et d'autorisation indépendante ont été retirés : ils ne testaient aucun comportement musical et bloquaient le dépôt malgré les builds réussis. Aucun reçu signé ni audit exhaustif n'est nécessaire pour déposer un candidat. La signature iOS reste nécessaire à l'installation, selon la procédure existante.

Le workflow ios.yml exécute les tests des classes de production C++, les scripts Mozaic livrés, les sanitizers, les tests natifs de persistance et de configuration, le build iOS et les scénarios du véritable AU sur simulateur. Les vérifications de paquet contrôlent versions, identifiants, exécutables arm64 et icônes. Les fichiers AUM privés restent hors du dépôt public ; leur préparation vérifie que seuls le titre et le script corrigé changent.

Les essais iPad viennent après le dépôt du candidat ; leur résultat et l'accord utilisateur restent nécessaires avant toute promotion dans COURANT validé.
