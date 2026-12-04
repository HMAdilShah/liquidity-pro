(function () {
  function barsFrom(payload) {
    return (payload.candles || []).map(function (candle) {
      return {
        time: Math.floor(Date.parse(candle.time) / 1000),
        open: candle.open,
        high: candle.high,
        low: candle.low,
        close: candle.close,
        volume: candle.volume || 0,
      };
    }).filter(function (bar) { return isFinite(bar.time); });
  }

  function paint(el, payload, fit) {
    var chart = el._lpChart;
    var series = el._lpSeries;
    var volume = el._lpVolume;
    if (!chart) {
      chart = LightweightCharts.createChart(el, {
        layout: { background: { color: "#0e1318" }, textColor: "#c5ced6" },
        grid: { vertLines: { color: "#1c242d" }, horzLines: { color: "#1c242d" } },
        crosshair: { mode: LightweightCharts.CrosshairMode.Normal },
        rightPriceScale: { borderColor: "#2a3440" },
        timeScale: { borderColor: "#2a3440", timeVisible: true, secondsVisible: false },
        autoSize: true,
      });
      series = chart.addCandlestickSeries({
        upColor: "#3dd68c",
        downColor: "#ff5d73",
        borderVisible: false,
        wickUpColor: "#3dd68c",
        wickDownColor: "#ff5d73",
      });
      volume = chart.addHistogramSeries({
        priceFormat: { type: "volume" },
        priceScaleId: "volume",
      });
      chart.priceScale("volume").applyOptions({ scaleMargins: { top: 0.82, bottom: 0 } });
      el._lpChart = chart;
      el._lpSeries = series;
      el._lpVolume = volume;
      el._lpLines = [];
      fit = true;
    }
    var bars = barsFrom(payload);
    var sample = bars.length ? Math.abs(bars[bars.length - 1].close) : 1;
    var precision = sample >= 100 ? 2 : sample >= 10 ? 3 : 5;
    series.applyOptions({ priceFormat: { type: "price", precision: precision, minMove: Math.pow(10, -precision) } });
    series.setData(bars);
    volume.setData(bars.map(function (bar) {
      return {
        time: bar.time,
        value: bar.volume || 0,
        color: bar.close >= bar.open ? "rgba(61,214,140,0.35)" : "rgba(255,93,115,0.35)",
      };
    }));
    (el._lpLines || []).forEach(function (priceLine) {
      series.removePriceLine(priceLine);
    });
    el._lpLines = [];
    var minP = Infinity;
    var maxP = -Infinity;
    bars.forEach(function (bar) {
      if (bar.low < minP) minP = bar.low;
      if (bar.high > maxP) maxP = bar.high;
    });
    var span = Math.max(maxP - minP, 0.0001);
    var pad = span * 0.08;
    var baseMin = minP;
    var baseMax = maxP;
    function nearPrice(price, slack) {
      return price !== null && price !== undefined && isFinite(price) && price >= baseMin - slack && price <= baseMax + slack;
    }
    function line(price, color, title, style, expand, width) {
      if (!nearPrice(price, expand ? span * 2 : span * 0.2)) return;
      if (expand) {
        if (price < minP) minP = price;
        if (price > maxP) maxP = price;
      }
      el._lpLines.push(series.createPriceLine({
        price: price,
        color: color,
        lineWidth: width || (title === "Last" ? 2 : 1),
        title: title,
        lineStyle: style == null ? 2 : style,
        axisLabelVisible: true,
      }));
    }
    function tradeLine(price, color, title) {
      if (price === null || price === undefined || !isFinite(price)) return;
      if (price < minP) minP = price;
      if (price > maxP) maxP = price;
      el._lpLines.push(series.createPriceLine({
        price: price,
        color: color,
        lineWidth: 2,
        title: title,
        lineStyle: 0,
        axisLabelVisible: true,
      }));
    }
    var decision = payload.decision || {};
    var levels = decision.levels || {};
    var entryPrice = levels.entry != null ? levels.entry : decision.entry;
    var stopPrice = levels.stop != null ? levels.stop : decision.stop;
    var tp1Price = levels.tp1 != null ? levels.tp1 : decision.tp1;
    var tp2Price = levels.tp2 != null ? levels.tp2 : decision.tp2;
    var tp3Price = levels.tp3 != null ? levels.tp3 : decision.tp3;
    var tradePrices = [entryPrice, stopPrice, tp1Price, tp2Price, tp3Price].filter(function (price) {
      return price !== null && price !== undefined && isFinite(price);
    });
    function covered(price) {
      if (price === null || price === undefined || !isFinite(price)) return true;
      return tradePrices.some(function (level) {
        return Math.abs(level - price) <= Math.max(Math.abs(level) * 0.00005, span * 0.004);
      });
    }
    tradeLine(entryPrice, "#d4a853", "Entry");
    tradeLine(stopPrice, "#ff5d73", "SL");
    tradeLine(tp1Price, "#3dd68c", "TP1");
    tradeLine(tp2Price, "#7dcea0", "TP2");
    tradeLine(tp3Price, "#5dade2", "TP3");
    if (!covered(levels.sweep_extreme)) line(levels.sweep_extreme, "#d4a853", "Sweep", 0, true, 1);
    if (!covered(levels.reclaim)) line(levels.reclaim, "#8ab4ff", "Reclaim", 0, true, 1);
    var quote = payload.quote || {};
    if (quote.status === "live" || quote.status === "delayed") {
      line(quote.price, "#e6edf3", "Last", 0, true);
    }
    (decision.liquidity || []).filter(function (pool) {
      return pool && pool.untouched && !pool.invalidated && !covered(pool.price);
    }).slice(-4).forEach(function (pool) {
      line(pool.price, pool.side === "BSL" ? "#8ab4ff" : "#c792ea", pool.side || "LQ", 1, false);
    });
    (decision.fvgs || []).filter(function (zone) {
      return zone && !zone.fully_mitigated && !zone.invalidated;
    }).slice(-2).forEach(function (zone) {
      var name = zone.direction === "bullish" ? "Bull FVG" : "Bear FVG";
      line(zone.lower, "#5dade2", name, 0, false);
      line(zone.upper, "#5dade2", "", 0, false);
    });
    (decision.order_blocks || []).filter(function (block) {
      return block && !block.mitigated && !block.invalidated;
    }).slice(-1).forEach(function (block) {
      line(block.lower, "#e0a15a", "OB", 3, false);
      line(block.upper, "#e0a15a", "", 3, false);
    });
    var rawMarkers = decision.markers || [];
    series.setMarkers(rawMarkers.map(function (marker) {
      var kind = marker.kind || "";
      var color = kind === "BUY" ? "#3dd68c" : kind === "SELL" ? "#ff5d73" : kind === "SWEEP" ? "#d4a853" : "#8ab4ff";
      var labeled = kind === "BUY" || kind === "SELL" || kind === "SWEEP";
      return {
        time: Math.floor(Date.parse(marker.time) / 1000),
        position: marker.direction === "bullish" ? "belowBar" : "aboveBar",
        color: color,
        shape: marker.direction === "bullish" ? "arrowUp" : "arrowDown",
        text: labeled ? kind : "",
      };
    }).filter(function (marker) { return isFinite(marker.time); }));
    series.applyOptions({
      autoscaleInfoProvider: function () {
        return { priceRange: { minValue: minP - pad, maxValue: maxP + pad } };
      },
    });
    if (fit) chart.timeScale().fitContent();
  }

  function mount(elementId, payloadJson) {
    var el = document.getElementById(elementId);
    if (!el || !window.LightweightCharts) return;
    var payload = JSON.parse(payloadJson);
    paint(el, payload, !el._lpChart);
  }

  window.liquidityChart = { mount: mount };
})();
