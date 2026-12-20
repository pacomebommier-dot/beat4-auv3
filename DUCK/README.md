# DUCK 0.1.5
Relier Preset Song State de BEAT 0.5.47 à DUCK. BEAT diffuse le layer sur le canal 10. Les commandes XONE restent suspendues avant le premier état valide.

AUv3 stéréo pour le BUS FINAL de BEAT4. Entrées Mix, Kick, Aux 1 et Aux 2. Les deux Aux sont facultatives et rejoignent Mix avant l’atténuation. Le signal Kick pilote l’atténuation et rejoint la sortie une seule fois. Pas de contrôle des faders de la session.

## Montage AUM

1. Insérer DUCK en tête des traitements sur la tranche BUS FINAL, après l’arrivée de DRY et WET. Conserver les positions des faders et l’ordre des traitements existants.
2. Sur la tranche BEAT, utiliser « Multi-bus Audio Unit instances » après le niveau du kick. Choisir l’entrée Kick de DUCK. Vérifier que la sortie directe du kick vers le bus A ne le double pas. Le kick doit entrer dans DUCK après le traitement BEAT de volume et de rampe. Vérifier ce point même si le niveau de la tranche AUM est réglé séparément.
3. Router XONE:K2 également vers l’entrée MIDI de DUCK. ENC3 correspond au CC2 relatif sur le canal MIDI 15. TOP3 correspond à la note 54 et remet Depth à zéro. BEAT garde la responsabilité du flash TOP3. DUCK mémorise Depth dans la session AUM. La valeur initiale est zéro.
4. Laisser Aux 1 et Aux 2 libres pour le montage actuel. Écarter l’ancien routage SIDECHAIN dédié et ses commandes MIDI sur cette variante d’essai.

À Depth zéro, la somme est à gain unitaire. À Depth 100 %, l’atténuation suit l’enveloppe du kick reçu, dans les limites de 0 à 100 %. Quand le kick s’arrête, la réduction retombe avec un relâchement de 25 ms (constante de temps). HOST STOP remet l’enveloppe à zéro.

## Build et contrôle

Générer le projet sur macOS avec XcodeGen, puis compiler avec Xcode.

    xcodegen generate
    xcodebuild -project DUCK.xcodeproj -scheme DuckApp -configuration Release -sdk iphoneos -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build

Signer l’app et son extension selon la procédure de test iPad. Vérifier les quatre entrées dans AUM, le premier kick après ouverture, ENC3 à 0/50/100 %, TOP3, ENC2 à zéro, le filtre de rampe, HOST STOP, la réouverture et la sortie audio unique du kick. Comparer la somme à gain unitaire au lot iPad de référence. Tester séparément chaque Aux branchée et débranchée.

Le test C++ du mélange et de l’enveloppe passe avec ASan/UBSan sous Linux. La compilation AUv3, la signature et la recette AUM restent à faire.

L’interface affiche la version du bundle, la profondeur ENC3, le témoin du kick après ENC2 et une courbe sur environ deux secondes de la réduction réelle du mix.
