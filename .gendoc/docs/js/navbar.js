// 上部のナビゲーションバーを、スクロール方向に応じて出し入れする
(function() {
    document.addEventListener('DOMContentLoaded', function() {
        var navbar = document.querySelector('.navbar');
        if (!navbar) return;

        var lastY = Math.max(window.pageYOffset, 0);
        // 画面上端より上に隠れている量(px)
        var hidden = 0;

        function setHidden(value, animate)
        {
            hidden = value;
            navbar.style.transition = animate ? '' : 'none';
            navbar.style.transform = hidden > 0 ? 'translateY(' + -hidden + 'px)' : '';
        }

        window.addEventListener('scroll', function() {
            // iOS 等のバウンススクロールで負値になることがある
            var y = Math.max(window.pageYOffset, 0);
            var delta = y - lastY;
            lastY = y;
            if (delta > 0)
            {
                // スクロールした分だけ動かし、ページと一緒に画面外へ流れるように見せる
                setHidden(Math.min(hidden + delta, navbar.offsetHeight), false);
            }
            else if (delta < 0 && hidden > 0)
            {
                setHidden(0, true);
            }
        });

        // キーボード操作でリンクにフォーカスした際、画面外に隠れたままにしない
        navbar.addEventListener('focusin', function() {
            setHidden(0, true);
        });
    });
})();
