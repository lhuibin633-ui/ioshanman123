(function () {
  if (window.__qmDetectorInstalled) return;
  window.__qmDetectorInstalled = true;

  var LAZY_ATTRS = [
    'data-original',
    'data-src',
    'data-lazy-src',
    'data-lazy',
    'data-url',
    'data-img',
    'data-image',
    'data-echo',
    'data-actualsrc',
    'data-ks-lazyload',
    'data-high-res-src',
    'file'
  ];

  var NOISE_CONTAINER_RE = /(^|[\s_-])(header|footer|nav|navbar|sidebar|aside|comment|disqus|reply|recommend|related|hot|rank|banner|advert|adsense|adbox|sponsor|promo|popup|modal|avatar|profile|share|social|toolbar|breadcrumb)([\s_-]|$)/i;
  var NOISE_URL_RE = /(logo|icon|favicon|avatar|badge|emoji|smiley|loading|spinner|placeholder|blank\.gif|spacer|pixel|1x1|doubleclick|googlesyndication|adserver|banner|qrcode|qr_code|wechat|telegram|discord|appstore|googleplay|download_btn)/i;
  var COMIC_CONTAINER_RE = /(comic|manga|manhwa|webtoon|chapter|reader|viewer|reading|pages|imglist|piclist|content|gallery|episode|toon)/i;

  function toAbsURL(raw) {
    if (!raw || typeof raw !== 'string') return '';
    var s = raw.trim();
    if (!s || s === '#' || s.indexOf('javascript:') === 0) return '';
    if (s.indexOf('data:image/') === 0) {
      return s.length > 800 ? s : '';
    }
    if (s.indexOf('blob:') === 0) return '';
    if (s.indexOf('//') === 0) {
      return (window.location.protocol || 'https:') + s;
    }
    try {
      return new URL(s, window.location.href).href;
    } catch (_) {
      return '';
    }
  }

  function pickBestSrcset(srcset) {
    if (!srcset || typeof srcset !== 'string') return '';
    var parts = srcset.split(',');
    var bestURL = '';
    var bestScore = -1;
    for (var i = 0; i < parts.length; i++) {
      var item = parts[i].trim();
      if (!item) continue;
      var tokens = item.split(/\s+/);
      var candidate = tokens[0];
      var weight = 1;
      if (tokens.length > 1) {
        var desc = tokens[1].toLowerCase();
        if (desc.endsWith('w')) weight = parseFloat(desc) || 1;
        else if (desc.endsWith('x')) weight = (parseFloat(desc) || 1) * 1000;
      }
      if (weight >= bestScore) {
        bestScore = weight;
        bestURL = candidate;
      }
    }
    return bestURL;
  }

  function resolveImgURL(img) {
    // 1. 优先高清懒加载属性（许多漫画站 src 放的是模糊占位图，data-original/data-src 才是高清原图）
    for (var i = 0; i < LAZY_ATTRS.length; i++) {
      var val = img.getAttribute(LAZY_ATTRS[i]);
      var abs = toAbsURL(val);
      if (abs && !NOISE_URL_RE.test(abs)) {
        return abs;
      }
    }
    // 2. srcset 选最高分辨率
    var srcset = img.getAttribute('data-srcset') || img.getAttribute('srcset') || '';
    if (!srcset && img.parentElement && img.parentElement.tagName === 'PICTURE') {
      var sources = img.parentElement.querySelectorAll('source');
      for (var s = 0; s < sources.length; s++) {
        var ss = sources[s].getAttribute('srcset') || sources[s].getAttribute('data-srcset');
        if (ss) {
          srcset = ss;
          break;
        }
      }
    }
    if (srcset) {
      var best = toAbsURL(pickBestSrcset(srcset));
      if (best && !NOISE_URL_RE.test(best)) return best;
    }
    // 3. currentSrc / src
    var cur = toAbsURL(img.currentSrc || img.getAttribute('src') || '');
    return cur;
  }

  function hasNoiseAncestor(el) {
    var cur = el;
    var depth = 0;
    while (cur && cur !== document.body && depth < 7) {
      var tag = (cur.tagName || '').toLowerCase();
      if (tag === 'header' || tag === 'footer' || tag === 'nav' || tag === 'aside') {
        return true;
      }
      var idCls = ((cur.id || '') + ' ' + (typeof cur.className === 'string' ? cur.className : '')).trim();
      if (idCls && NOISE_CONTAINER_RE.test(idCls) && !COMIC_CONTAINER_RE.test(idCls)) {
        return true;
      }
      cur = cur.parentElement;
      depth++;
    }
    return false;
  }

  function hasComicAncestor(el) {
    var cur = el;
    var depth = 0;
    while (cur && cur !== document.body && depth < 7) {
      var idCls = ((cur.id || '') + ' ' + (typeof cur.className === 'string' ? cur.className : '')).trim();
      if (idCls && COMIC_CONTAINER_RE.test(idCls)) {
        return true;
      }
      cur = cur.parentElement;
      depth++;
    }
    return false;
  }

  function isVisibleElement(el) {
    try {
      var cs = window.getComputedStyle(el);
      if (!cs) return true;
      if (cs.display === 'none' || cs.visibility === 'hidden' || parseFloat(cs.opacity || '1') === 0) {
        return false;
      }
    } catch (_) {}
    return true;
  }

  function collectComicImages() {
    var seen = Object.create(null);
    var results = [];
    var nodes = document.querySelectorAll('img, canvas');
    var limit = Math.min(nodes.length, 600);

    for (var i = 0; i < limit; i++) {
      var node = nodes[i];
      if (!node || !isVisibleElement(node)) continue;
      if (hasNoiseAncestor(node)) continue;

      var tag = (node.tagName || '').toLowerCase();
      var rect = node.getBoundingClientRect ? node.getBoundingClientRect() : { width: 0, height: 0 };

      if (tag === 'canvas') {
        var cw = node.width || Math.round(rect.width);
        var ch = node.height || Math.round(rect.height);
        if (cw < 280 || ch < 260) continue;
        // 避免超宽细长条广告 canvas
        if (ch > 0 && cw / ch > 5.5 && ch < 180) continue;
        try {
          var dataURL = node.toDataURL('image/jpeg', 0.94);
          if (dataURL && dataURL.length > 4000 && !seen[dataURL]) {
            seen[dataURL] = true;
            results.push({
              url: dataURL,
              width: cw,
              height: ch,
              score: hasComicAncestor(node) ? 95 : 80,
              isCanvas: true
            });
          }
        } catch (_) {
          // 跨域 tainted canvas 跳过
        }
        continue;
      }

      var imgURL = resolveImgURL(node);
      if (!imgURL || seen[imgURL]) continue;
      if (NOISE_URL_RE.test(imgURL)) continue;
      if (/\.svg(\?|$)/i.test(imgURL)) continue;

      var natW = node.naturalWidth || 0;
      var natH = node.naturalHeight || 0;
      var renW = Math.round(rect.width || 0);
      var renH = Math.round(rect.height || 0);
      var w = natW || renW;
      var h = natH || renH;

      var inComicBox = hasComicAncestor(node);
      var hasLazyAttr = false;
      for (var la = 0; la < LAZY_ATTRS.length; la++) {
        if (node.getAttribute(LAZY_ATTRS[la])) {
          hasLazyAttr = true;
          break;
        }
      }

      // 如果图片已加载完成，严格过滤小图标和横向细长条广告
      if (natW > 0 && natH > 0) {
        if (natW < 220 || natH < 160) continue;
        var ratio = natW / natH;
        if (ratio > 5.2 && natH < 200) continue;
        if (natW <= 360 && natH <= 360 && !inComicBox) continue;
      } else if (renW > 0 && renH > 0) {
        if (renW < 180 && !hasLazyAttr) continue;
        if (renH < 120 && !hasLazyAttr) continue;
      } else if (!inComicBox && !hasLazyAttr) {
        continue;
      }

      var score = 40;
      if (inComicBox) score += 35;
      if (natW >= 500) score += 20;
      if (natH >= 600) score += 20;
      if (hasLazyAttr) score += 10;

      seen[imgURL] = true;
      results.push({
        url: imgURL,
        width: w,
        height: h,
        score: score,
        isCanvas: false
      });
    }

    return results;
  }

  function snapshotComicDocument() {
    var og = document.querySelector('meta[property="og:image"], meta[name="twitter:image"]');
    var ogImage = og ? toAbsURL(og.getAttribute('content') || '') : '';
    var images = collectComicImages();
    var html = document.documentElement ? document.documentElement.outerHTML : '';
    if (html.length > 2200000) {
      html = html.slice(0, 2200000);
    }
    return {
      url: window.location.href || '',
      title: document.title || '',
      ogImage: ogImage,
      images: images,
      html: html
    };
  }

  window.__qmSnapshotComic = snapshotComicDocument;

  window.__qmTriggerLazyLoad = function () {
    try {
      var docHeight = Math.max(
        document.body ? document.body.scrollHeight : 0,
        document.documentElement ? document.documentElement.scrollHeight : 0
      );
      var steps = Math.min(8, Math.max(2, Math.ceil(docHeight / 1600)));
      for (var i = 1; i <= steps; i++) {
        window.scrollTo(0, Math.round((docHeight * i) / steps));
      }
      window.scrollTo(0, 0);
    } catch (_) {}
  };

  var TOC_EXPAND_TEXT_RE = /^(展开全部|展開全部|展开更多|展開更多|展开剩余|展開剩餘|显示全部|顯示全部|查看全部|查看全部章[节節]|查看全部[话話]|全部章[节節]|全部[话話]数?|更多章[节節]|加载更多|加載更多|点击加载更多|點擊加載更多|展开目录|展開目錄|全部目录|全部目錄|show\s*more|load\s*more|show\s*all|view\s*all|all\s*chapters|expand\s*all|more\s*chapters|더보기|전체보기|모두보기|もっと見る|すべて表示)(\s*[（(].{0,16}[）)]|\s*\+?\d+|\s*[▼▾↓>»]+)?$/i;
  var TOC_EXPAND_LOOSE_RE = /(展开全部|展開全部|展开剩余|展開剩餘|展开更多|展開更多|显示全部|顯示全部|加载更多|加載更多|更多章[节節]|全部章[节節]|查看全部|load\s*more|show\s*more|show\s*all|더보기|전체보기)/i;
  var TOC_EXPAND_CLASS_RE = /(expand|load[-_]?more|show[-_]?more|show[-_]?all|chapter[-_]?more|more[-_]?chapter|all[-_]?chapter|view[-_]?all|unfold|open[-_]?all)/i;

  window.__qmExpandTocPage = function () {
    var clicked = 0;
    try {
      // 1. 尝试取消常见的目录容器高度折叠（CSS max-height / hidden class 折叠）
      var collapsed = document.querySelectorAll('.chapter-list, .chapters-list, .chapter_list, .episode-list, .detail-list-select, #chapter-list, #chapterlist, #detail-list-select, .listing-chapters_wrap, .version-chap');
      for (var c = 0; c < collapsed.length; c++) {
        var box = collapsed[c];
        if (!box || !box.style) continue;
        var cs = window.getComputedStyle(box);
        if (cs && (cs.maxHeight !== 'none' || cs.overflowY === 'hidden')) {
          box.style.maxHeight = 'none';
          box.style.height = 'auto';
          box.style.overflow = 'visible';
        }
        var hiddenChildren = box.querySelectorAll('li[style*="display: none"], li[style*="display:none"], li.hide, li.hidden, div.hide, div.hidden');
        for (var h = 0; h < hiddenChildren.length; h++) {
          hiddenChildren[h].style.display = '';
          hiddenChildren[h].classList.remove('hide', 'hidden');
        }
      }

      // 2. 自动点击安全的页内「展开全部 / 加载更多」按钮（避免触发跳转到其他 URL）
      var candidates = document.querySelectorAll('button, a, span, div, li, p');
      var limit = Math.min(candidates.length, 1200);
      for (var i = 0; i < limit && clicked < 4; i++) {
        var el = candidates[i];
        if (!el || !isVisibleElement(el)) continue;
        if (el.getAttribute('data-qm-expanded') === '1') continue;
        if (el.children && el.children.length > 3) continue;

        var tag = (el.tagName || '').toLowerCase();
        if (tag === 'a') {
          var href = (el.getAttribute('href') || '').trim().toLowerCase();
          // 若是真实页面跳转链接，留给原生分页/完整目录抓取处理，不在页内盲点
          if (href && href !== '#' && href.indexOf('#') !== 0 && href.indexOf('javascript:') !== 0) {
            continue;
          }
        }

        var text = (el.innerText || el.textContent || '').replace(/\s+/g, ' ').trim();
        if (!text || text.length > 32) continue;

        var idCls = ((el.id || '') + ' ' + (typeof el.className === 'string' ? el.className : '')).trim();
        var isMatch = TOC_EXPAND_TEXT_RE.test(text)
          || (text.length <= 18 && TOC_EXPAND_LOOSE_RE.test(text) && (tag === 'button' || tag === 'a' || el.onclick || TOC_EXPAND_CLASS_RE.test(idCls)));

        if (isMatch) {
          el.setAttribute('data-qm-expanded', '1');
          try {
            el.click();
            clicked++;
          } catch (_) {}
        }
      }

      // 3. 滚动到页面底部触发无限滚动目录加载
      var docHeight = Math.max(
        document.body ? document.body.scrollHeight : 0,
        document.documentElement ? document.documentElement.scrollHeight : 0
      );
      window.scrollTo(0, docHeight);
    } catch (_) {}

    return {
      clicked: clicked,
      linkCount: document.querySelectorAll('a[href], option[value]').length,
      scrollHeight: document.documentElement ? document.documentElement.scrollHeight : 0
    };
  };

  window.__qmTriggerDetect = function () {
    try {
      if (!window.webkit || !window.webkit.messageHandlers || !window.webkit.messageHandlers.qmComicSnapshot) {
        return;
      }
      var snap = snapshotComicDocument();
      if (!snap || !snap.url) return;
      window.webkit.messageHandlers.qmComicSnapshot.postMessage(snap);
    } catch (_) {}
  };
})();
